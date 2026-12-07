package com.eddamcore.bodego

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Gestor nativo Android Bluetooth Low Energy (BLE GATT) para mini impresoras térmicas
 * tipo "Cat Printer" (SC03h, GB01, GB02, GT01, MX05/06/08/10, YT01).
 *
 * Implementa:
 * - Gestión de permisos BLE en tiempo de ejecución (Android 6–14+).
 * - Escaneo BLE con detección automática de modelos compatibles y servicio 0xAE30/0xAF30.
 * - Conexión GATT directa (sin PIN), negociación de MTU y habilitación de notificaciones 0xAE02.
 * - Transmisión fragmentada de tramas 0x5178 con control de flujo y telemetría de progreso real.
 */
class CatPrinterBleManager(private val activity: Activity) {

    companion object {
        const val PERMISSION_REQUEST_CODE = 4092

        // UUIDs estándar de Cat Printer (protocolo 0x5178 / PD01)
        private val SERVICE_UUID_AE30: UUID = UUID.fromString("0000ae30-0000-1000-8000-00805f9b34fb")
        private val SERVICE_UUID_AF30: UUID = UUID.fromString("0000af30-0000-1000-8000-00805f9b34fb")
        private val CHAR_WRITE_UUID_AE01: UUID = UUID.fromString("0000ae01-0000-1000-8000-00805f9b34fb")
        private val CHAR_NOTIFY_UUID_AE02: UUID = UUID.fromString("0000ae02-0000-1000-8000-00805f9b34fb")
        private val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

        private val KNOWN_NAME_PREFIXES = listOf(
            "SC03", "GB01", "GB02", "GB03", "GT01",
            "MX05", "MX06", "MX08", "MX10", "YT01", "PD01", "CAT"
        )
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var activeScanner: BluetoothLeScanner? = null
    private var activeScanCallback: ScanCallback? = null
    private val discoveredDevices = LinkedHashMap<String, MutableMap<String, Any>>()

    fun setEventSink(sink: EventChannel.EventSink?) {
        eventSink = sink
    }

    private fun getBluetoothAdapter(): BluetoothAdapter? {
        val bm = activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        return bm?.adapter
    }

    fun hasBlePermissions(): Boolean {
        return getRequiredPermissions().all { perm ->
            ContextCompat.checkSelfPermission(activity, perm) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun getRequiredPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION
            )
        } else {
            arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION
            )
        }
    }

    fun requestBlePermissions(result: MethodChannel.Result) {
        if (hasBlePermissions()) {
            result.success(true)
            return
        }
        pendingPermissionResult?.error("CANCELLED", "Nueva solicitud de permisos iniciada", null)
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(activity, getRequiredPermissions(), PERMISSION_REQUEST_CODE)
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
        return true
    }

    private fun isKnownCatPrinterName(name: String?): Boolean {
        if (name.isNullOrBlank()) return false
        val upper = name.uppercase()
        return KNOWN_NAME_PREFIXES.any { upper.startsWith(it) || upper.contains(it) }
    }

    @SuppressLint("MissingPermission")
    fun scanBlePrinters(durationMs: Long, result: MethodChannel.Result) {
        if (!hasBlePermissions()) {
            result.error("PERMISSION_DENIED", "Faltan permisos de Bluetooth BLE para escanear", null)
            return
        }

        val adapter = getBluetoothAdapter()
        if (adapter == null || !adapter.isEnabled) {
            result.error("BT_DISABLED", "El Bluetooth está apagado", null)
            return
        }

        val scanner = adapter.bluetoothLeScanner
        if (scanner == null) {
            result.error("NO_BLE_SCANNER", "Escáner BLE no disponible en este dispositivo", null)
            return
        }

        stopBleScanInternal()
        discoveredDevices.clear()
        activeScanner = scanner

        val callback = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, scanResult: ScanResult) {
                processScanResult(scanResult)
            }

            override fun onBatchScanResults(results: MutableList<ScanResult>) {
                for (r in results) {
                    processScanResult(r)
                }
            }

            override fun onScanFailed(errorCode: Int) {
                mainHandler.post {
                    stopBleScanInternal()
                    result.error("SCAN_FAILED", "Error BLE al escanear (código $errorCode)", null)
                }
            }
        }

        activeScanCallback = callback

        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
            .build()

        try {
            scanner.startScan(null, settings, callback)
        } catch (e: Exception) {
            activeScanCallback = null
            result.error("SCAN_ERROR", e.localizedMessage, null)
            return
        }

        val clampedDuration = durationMs.coerceIn(1200L, 6000L)
        mainHandler.postDelayed({
            if (activeScanCallback === callback) {
                stopBleScanInternal()
                val list = discoveredDevices.values.sortedWith(
                    compareByDescending<Map<String, Any>> { it["isCatPrinter"] as? Boolean ?: false }
                        .thenByDescending { it["rssi"] as? Int ?: -100 }
                )
                result.success(list)
            }
        }, clampedDuration)
    }

    @SuppressLint("MissingPermission")
    private fun processScanResult(scanResult: ScanResult) {
        val device = scanResult.device ?: return
        val address = device.address ?: return
        val deviceName = try {
            scanResult.scanRecord?.deviceName ?: device.name
        } catch (_: SecurityException) {
            null
        } ?: ""

        val serviceUuids = scanResult.scanRecord?.serviceUuids?.map { it.uuid } ?: emptyList()
        val hasCatService = serviceUuids.any { it == SERVICE_UUID_AE30 || it == SERVICE_UUID_AF30 }
        val isCat = hasCatService || isKnownCatPrinterName(deviceName)

        // Filtrar dispositivos anónimos que no son Cat Printer para no saturar la lista
        if (deviceName.isBlank() && !isCat) return

        val displayName = if (deviceName.isNotBlank()) deviceName else "Cat Printer ($address)"
        val entry = mutableMapOf<String, Any>(
            "id" to address,
            "name" to displayName,
            "address" to address,
            "type" to "ble",
            "rssi" to scanResult.rssi,
            "paperWidth" to 58,
            "isPaired" to (device.bondState == BluetoothDevice.BOND_BONDED),
            "isCatPrinter" to isCat
        )
        discoveredDevices[address] = entry
    }

    @SuppressLint("MissingPermission")
    fun stopBleScan() {
        stopBleScanInternal()
    }

    @SuppressLint("MissingPermission")
    private fun stopBleScanInternal() {
        val scanner = activeScanner
        val cb = activeScanCallback
        activeScanner = null
        activeScanCallback = null
        if (scanner != null && cb != null) {
            try {
                scanner.stopScan(cb)
            } catch (_: Exception) {}
        }
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    /**
     * Conecta por GATT a la Cat Printer, negocia MTU, habilita notificaciones 0xAE02
     * y envía el flujo de bytes (paquetes 0x5178) respetando el tamaño del MTU y control de flujo.
     */
    @SuppressLint("MissingPermission")
    fun printPackets(address: String, payloadBytes: ByteArray, result: MethodChannel.Result) {
        if (!hasBlePermissions()) {
            result.error("PERMISSION_DENIED", "Faltan permisos de Bluetooth BLE para imprimir", null)
            return
        }

        val adapter = getBluetoothAdapter()
        if (adapter == null || !adapter.isEnabled) {
            result.error("BT_DISABLED", "El Bluetooth está apagado", null)
            return
        }

        stopBleScanInternal()

        Thread {
            var gatt: BluetoothGatt? = null
            try {
                val device = adapter.getRemoteDevice(address)
                val readyLatch = CountDownLatch(1)
                val mtuLatch = CountDownLatch(1)
                val cccdLatch = CountDownLatch(1)
                var writeAckLatch: CountDownLatch? = null

                val connectedOk = AtomicBoolean(false)
                val servicesReady = AtomicBoolean(false)
                val flowPaused = AtomicBoolean(false)
                val paperEmptyDetected = AtomicBoolean(false)
                val negotiatedMtu = AtomicInteger(23)
                var failureMessage: String? = null

                var writeChar: BluetoothGattCharacteristic? = null
                var notifyChar: BluetoothGattCharacteristic? = null

                val gattCallback = object : BluetoothGattCallback() {
                    override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
                        if (status != BluetoothGatt.GATT_SUCCESS && newState == BluetoothProfile.STATE_DISCONNECTED) {
                            failureMessage = "Desconexión GATT (código $status)"
                            readyLatch.countDown()
                            return
                        }
                        if (newState == BluetoothProfile.STATE_CONNECTED) {
                            connectedOk.set(true)
                            emitEvent(mapOf(
                                "type" to "state",
                                "phase" to "discovering",
                                "progress" to 0.08
                            ))
                            g.discoverServices()
                        } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                            if (!servicesReady.get()) {
                                failureMessage = "La impresora cerró la conexión antes de iniciar"
                                readyLatch.countDown()
                            }
                        }
                    }

                    override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
                        if (status != BluetoothGatt.GATT_SUCCESS) {
                            failureMessage = "Error descubriendo servicios BLE ($status)"
                            readyLatch.countDown()
                            return
                        }

                        val service = g.getService(SERVICE_UUID_AE30) ?: g.getService(SERVICE_UUID_AF30)
                        if (service == null) {
                            failureMessage = "El dispositivo no expone el servicio BLE de Cat Printer (0xAE30)"
                            readyLatch.countDown()
                            return
                        }

                        writeChar = service.getCharacteristic(CHAR_WRITE_UUID_AE01)
                            ?: service.characteristics.firstOrNull {
                                (it.properties and (BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE or BluetoothGattCharacteristic.PROPERTY_WRITE)) != 0
                            }

                        notifyChar = service.getCharacteristic(CHAR_NOTIFY_UUID_AE02)
                            ?: service.characteristics.firstOrNull {
                                (it.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY) != 0
                            }

                        if (writeChar == null) {
                            failureMessage = "No se encontró la característica de escritura 0xAE01"
                            readyLatch.countDown()
                            return
                        }

                        servicesReady.set(true)
                        readyLatch.countDown()
                    }

                    override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) {
                        if (status == BluetoothGatt.GATT_SUCCESS && mtu > 23) {
                            negotiatedMtu.set(mtu)
                        }
                        mtuLatch.countDown()
                    }

                    override fun onDescriptorWrite(
                        g: BluetoothGatt,
                        descriptor: BluetoothGattDescriptor,
                        status: Int
                    ) {
                        cccdLatch.countDown()
                    }

                    override fun onCharacteristicWrite(
                        g: BluetoothGatt,
                        characteristic: BluetoothGattCharacteristic,
                        status: Int
                    ) {
                        writeAckLatch?.countDown()
                    }

                    @Suppress("DEPRECATION")
                    override fun onCharacteristicChanged(
                        g: BluetoothGatt,
                        characteristic: BluetoothGattCharacteristic
                    ) {
                        handleNotification(characteristic.value, flowPaused, paperEmptyDetected)
                    }

                    override fun onCharacteristicChanged(
                        g: BluetoothGatt,
                        characteristic: BluetoothGattCharacteristic,
                        value: ByteArray
                    ) {
                        handleNotification(value, flowPaused, paperEmptyDetected)
                    }
                }

                emitEvent(mapOf(
                    "type" to "state",
                    "phase" to "connecting",
                    "progress" to 0.04
                ))

                gatt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    device.connectGatt(activity, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
                } else {
                    device.connectGatt(activity, false, gattCallback)
                }

                if (!readyLatch.await(8, TimeUnit.SECONDS) || !servicesReady.get() || writeChar == null) {
                    val err = failureMessage ?: "Tiempo de espera agotado conectando por BLE con $address"
                    mainHandler.post { result.error("BLE_CONNECT_FAILED", err, null) }
                    return@Thread
                }

                // 1. Negociar MTU amplio para acelerar la transferencia del mapa de bits
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                    if (gatt.requestMtu(247)) {
                        mtuLatch.await(1500, TimeUnit.MILLISECONDS)
                    }
                }

                // 2. Habilitar notificaciones en 0xAE02 (control de flujo y alertas de papel)
                notifyChar?.let { nc ->
                    gatt.setCharacteristicNotification(nc, true)
                    val cccd = nc.getDescriptor(CCCD_UUID)
                    if (cccd != null) {
                        writeDescriptorCompat(gatt, cccd, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)
                        cccdLatch.await(1200, TimeUnit.MILLISECONDS)
                    }
                }

                val targetChar = writeChar!!
                val supportsNoResp = (targetChar.properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE) != 0
                val writeType = if (supportsNoResp) {
                    BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                } else {
                    BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                }

                // Reservar 3 bytes de cabecera ATT; tope conservador de 180 bytes para estabilidad en chips económicos (SC03h/GB01)
                val chunkSize = (negotiatedMtu.get() - 3).coerceIn(20, 180)
                val totalBytes = payloadBytes.size
                var offset = 0
                var lastReportedPct = -1

                emitEvent(mapOf(
                    "type" to "progress",
                    "phase" to "transmitting",
                    "progress" to 0.15,
                    "sentBytes" to 0,
                    "totalBytes" to totalBytes
                ))

                while (offset < totalBytes) {
                    // Respetar señal de pausa XOFF si la impresora reporta búfer lleno
                    var waitLoops = 0
                    while (flowPaused.get() && waitLoops < 100) {
                        Thread.sleep(30)
                        waitLoops++
                    }

                    if (paperEmptyDetected.get()) {
                        emitEvent(mapOf(
                            "type" to "error",
                            "phase" to "paperEmpty",
                            "message" to "La impresora reportó falta de papel o tapa abierta"
                        ))
                        mainHandler.post {
                            result.error("PAPER_EMPTY", "Sin papel en la impresora BLE", null)
                        }
                        return@Thread
                    }

                    val end = (offset + chunkSize).coerceAtMost(totalBytes)
                    val chunk = payloadBytes.copyOfRange(offset, end)

                    if (!supportsNoResp) {
                        writeAckLatch = CountDownLatch(1)
                    }

                    val ok = writeCharacteristicCompat(gatt, targetChar, chunk, writeType)
                    if (!ok) {
                        // Pequeño reintento ante saturación momentánea del stack BLE Android
                        Thread.sleep(25)
                        val retryOk = writeCharacteristicCompat(gatt, targetChar, chunk, writeType)
                        if (!retryOk) {
                            mainHandler.post {
                                result.error("BLE_WRITE_FAILED", "Error enviando datos BLE en byte $offset/$totalBytes", null)
                            }
                            return@Thread
                        }
                    }

                    if (!supportsNoResp) {
                        writeAckLatch?.await(800, TimeUnit.MILLISECONDS)
                    } else {
                        // Ritmo estable para evitar desbordamiento del buffer UART interno del chip SC03h/GB01
                        Thread.sleep(if (chunkSize >= 100) 14L else 8L)
                    }

                    offset = end
                    val ratio = offset.toDouble() / totalBytes.toDouble()
                    val pct = (ratio * 100).toInt()
                    if (pct != lastReportedPct && (pct % 3 == 0 || offset == totalBytes)) {
                        lastReportedPct = pct
                        val mappedProgress = 0.15 + (ratio * 0.80)
                        emitEvent(mapOf(
                            "type" to "progress",
                            "phase" to "processing",
                            "progress" to mappedProgress,
                            "sentBytes" to offset,
                            "totalBytes" to totalBytes
                        ))
                    }
                }

                // Pausa breve para que el cabezal termine de arrastrar el papel final (feed)
                emitEvent(mapOf(
                    "type" to "progress",
                    "phase" to "ejecting",
                    "progress" to 0.97,
                    "sentBytes" to totalBytes,
                    "totalBytes" to totalBytes
                ))
                Thread.sleep(450)

                mainHandler.post { result.success(true) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("BLE_PRINT_EXCEPTION", e.localizedMessage ?: "Error BLE desconocido", null)
                }
            } finally {
                try {
                    gatt?.disconnect()
                    gatt?.close()
                } catch (_: Exception) {}
            }
        }.start()
    }

    private fun handleNotification(
        data: ByteArray?,
        flowPaused: AtomicBoolean,
        paperEmptyDetected: AtomicBoolean
    ) {
        if (data == null || data.size < 7) return
        // Verificar cabecera 0x51 0x78
        if ((data[0].toInt() and 0xFF) != 0x51 || (data[1].toInt() and 0xFF) != 0x78) return

        val cmd = data[2].toInt() and 0xFF
        val payload0 = data[6].toInt() and 0xFF

        when (cmd) {
            // Control de flujo BLE (AE / flujo XOFF-XON)
            0xAE -> {
                if (payload0 == 0x10) {
                    flowPaused.set(true)
                } else if (payload0 == 0x00) {
                    flowPaused.set(false)
                }
            }
            // Estado del dispositivo (0xA3): bit 0 suele indicar falta de papel
            0xA3 -> {
                if ((payload0 and 0x01) != 0) {
                    paperEmptyDetected.set(true)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun writeCharacteristicCompat(
        gatt: BluetoothGatt,
        characteristic: BluetoothGattCharacteristic,
        value: ByteArray,
        writeType: Int
    ): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val statusCode = gatt.writeCharacteristic(characteristic, value, writeType)
            statusCode == BluetoothGatt.GATT_SUCCESS
        } else {
            characteristic.writeType = writeType
            characteristic.value = value
            gatt.writeCharacteristic(characteristic)
        }
    }

    @Suppress("DEPRECATION")
    private fun writeDescriptorCompat(
        gatt: BluetoothGatt,
        descriptor: BluetoothGattDescriptor,
        value: ByteArray
    ): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val statusCode = gatt.writeDescriptor(descriptor, value)
            statusCode == BluetoothGatt.GATT_SUCCESS
        } else {
            descriptor.value = value
            gatt.writeDescriptor(descriptor)
        }
    }

    fun dispose() {
        stopBleScanInternal()
        pendingPermissionResult = null
    }
}

