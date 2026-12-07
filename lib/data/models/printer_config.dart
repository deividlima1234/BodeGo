/// Modelo de Configuración de la Impresora en BodeGo
/// (Térmica POS, Mini Térmica BLE "Cat Printer" e Inyección de Tinta / A4).
class PrinterConfig {
  final String printerType; // 'thermal' (POS), 'cat_printer' (BLE Bitmap) o 'inkjet_system' (Epson, HP, Canon, etc.)
  final String inkjetPaperFormat; // 'half_a4_vertical' (105x297mm con corte final), 'full_a4' (210x297mm), 'strip_80mm'
  final String inkjetPrinterModel; // Modelo seleccionado para tinta (ej: 'Canon MegaTank G3110', 'Epson EcoTank L7590')
  final String inkjetMode; // 'direct_ipp' (0 ventanas) o 'android_spooler' (1 toque Android Print)
  final String inkjetPrinterIp; // Dirección IP de la impresora de tinta (ej: '192.168.22.1')
  final int inkjetPrinterPort; // Puerto de red: 631 (IPP estándar) o 9100 (RAW)
  final String deviceName;
  final String deviceAddress;
  final String connectionType; // 'bluetooth', 'ble', 'wifi', 'usb'
  final int paperWidthMm; // 58 o 80 (para térmica)
  final String catPrinterEnergy; // 'light', 'medium', 'dark' (densidad de quemado BLE)
  final int catPrinterFeedLines; // Pasos de avance final para rasgado limpio
  final bool autoPrintOnSale;
  final bool soundOnPrint;
  final int numberOfCopies; // 1 o 2
  final bool isConnected;
  final DateTime? lastConnectedAt;

  const PrinterConfig({
    this.printerType = 'thermal',
    this.inkjetPaperFormat = 'half_a4_vertical',
    this.inkjetPrinterModel = 'Canon MegaTank G3110',
    this.inkjetMode = 'direct_ipp',
    this.inkjetPrinterIp = '192.168.22.1',
    this.inkjetPrinterPort = 631,
    this.deviceName = 'Sin impresora vinculada',
    this.deviceAddress = '',
    this.connectionType = 'bluetooth',
    this.paperWidthMm = 58,
    this.catPrinterEnergy = 'medium',
    this.catPrinterFeedLines = 110,
    this.autoPrintOnSale = true,
    this.soundOnPrint = true,
    this.numberOfCopies = 1,
    this.isConnected = false,
    this.lastConnectedAt,
  });

  bool get isInkjet => printerType == 'inkjet_system';
  bool get isThermal => printerType == 'thermal';
  bool get isCatPrinter => printerType == 'cat_printer';
  bool get isDirectIpp => isInkjet && inkjetMode == 'direct_ipp';
  bool get isReadyToPrint => isInkjet || isConnected;

  PrinterConfig copyWith({
    String? printerType,
    String? inkjetPaperFormat,
    String? inkjetPrinterModel,
    String? inkjetMode,
    String? inkjetPrinterIp,
    int? inkjetPrinterPort,
    String? deviceName,
    String? deviceAddress,
    String? connectionType,
    int? paperWidthMm,
    String? catPrinterEnergy,
    int? catPrinterFeedLines,
    bool? autoPrintOnSale,
    bool? soundOnPrint,
    int? numberOfCopies,
    bool? isConnected,
    DateTime? lastConnectedAt,
  }) {
    return PrinterConfig(
      printerType: printerType ?? this.printerType,
      inkjetPaperFormat: inkjetPaperFormat ?? this.inkjetPaperFormat,
      inkjetPrinterModel: inkjetPrinterModel ?? this.inkjetPrinterModel,
      inkjetMode: inkjetMode ?? this.inkjetMode,
      inkjetPrinterIp: inkjetPrinterIp ?? this.inkjetPrinterIp,
      inkjetPrinterPort: inkjetPrinterPort ?? this.inkjetPrinterPort,
      deviceName: deviceName ?? this.deviceName,
      deviceAddress: deviceAddress ?? this.deviceAddress,
      connectionType: connectionType ?? this.connectionType,
      paperWidthMm: paperWidthMm ?? this.paperWidthMm,
      catPrinterEnergy: catPrinterEnergy ?? this.catPrinterEnergy,
      catPrinterFeedLines: catPrinterFeedLines ?? this.catPrinterFeedLines,
      autoPrintOnSale: autoPrintOnSale ?? this.autoPrintOnSale,
      soundOnPrint: soundOnPrint ?? this.soundOnPrint,
      numberOfCopies: numberOfCopies ?? this.numberOfCopies,
      isConnected: isConnected ?? this.isConnected,
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'printerType': printerType,
      'inkjetPaperFormat': inkjetPaperFormat,
      'inkjetPrinterModel': inkjetPrinterModel,
      'inkjetMode': inkjetMode,
      'inkjetPrinterIp': inkjetPrinterIp,
      'inkjetPrinterPort': inkjetPrinterPort,
      'deviceName': deviceName,
      'deviceAddress': deviceAddress,
      'connectionType': connectionType,
      'paperWidthMm': paperWidthMm,
      'catPrinterEnergy': catPrinterEnergy,
      'catPrinterFeedLines': catPrinterFeedLines,
      'autoPrintOnSale': autoPrintOnSale,
      'soundOnPrint': soundOnPrint,
      'numberOfCopies': numberOfCopies,
      'isConnected': isConnected,
      'lastConnectedAt': lastConnectedAt?.toIso8601String(),
    };
  }

  factory PrinterConfig.fromJson(Map<String, dynamic> json) {
    return PrinterConfig(
      printerType: json['printerType'] as String? ?? 'thermal',
      inkjetPaperFormat: json['inkjetPaperFormat'] as String? ?? 'half_a4_vertical',
      inkjetPrinterModel: json['inkjetPrinterModel'] as String? ?? 'Canon MegaTank G3110',
      inkjetMode: json['inkjetMode'] as String? ?? 'direct_ipp',
      inkjetPrinterIp: json['inkjetPrinterIp'] as String? ?? '192.168.22.1',
      inkjetPrinterPort: json['inkjetPrinterPort'] as int? ?? 631,
      deviceName: json['deviceName'] as String? ?? 'Sin impresora vinculada',
      deviceAddress: json['deviceAddress'] as String? ?? '',
      connectionType: json['connectionType'] as String? ?? 'bluetooth',
      paperWidthMm: json['paperWidthMm'] as int? ?? 58,
      catPrinterEnergy: json['catPrinterEnergy'] as String? ?? 'medium',
      catPrinterFeedLines: json['catPrinterFeedLines'] as int? ?? 110,
      autoPrintOnSale: json['autoPrintOnSale'] as bool? ?? true,
      soundOnPrint: json['soundOnPrint'] as bool? ?? true,
      numberOfCopies: json['numberOfCopies'] as int? ?? 1,
      isConnected: json['isConnected'] as bool? ?? false,
      lastConnectedAt: json['lastConnectedAt'] != null
          ? DateTime.tryParse(json['lastConnectedAt'] as String)
          : null,
    );
  }
}

/// Dispositivo de impresora térmica detectado durante el escaneo
class DiscoveredPrinter {
  final String id;
  final String name;
  final String address;
  final String type; // 'bluetooth', 'ble', 'wifi', 'usb'
  final int rssi; // Señal (ej: -50 dBm)
  final int paperWidth; // 58 o 80
  final bool isPaired;
  final bool isCatPrinter;

  const DiscoveredPrinter({
    required this.id,
    required this.name,
    required this.address,
    required this.type,
    required this.rssi,
    required this.paperWidth,
    this.isPaired = false,
    this.isCatPrinter = false,
  });
}
