import 'dart:typed_data';

/// Nivel de energía térmica (densidad de quemado) para Cat Printers (0xAF).
enum CatPrinterEnergy {
  light,
  medium,
  dark,
}

/// Codificador puro en Dart del protocolo binario propietario `0x5178` (PD01)
/// utilizado por impresoras térmicas BLE tipo "Cat Printer" (SC03h, GB01, GB02, GT01, MX06).
///
/// Características técnicas del protocolo:
/// - Ancho fijo del cabezal: 384 puntos (48 bytes por línea horizontal, ~48 mm a 203 DPI).
/// - Empaquetado monocromático: 1 bit por píxel, orden LSB-first (bit 0 = píxel izquierdo),
///   donde `1` = quemar punto negro y `0` = blanco.
/// - Estructura de trama: `[0x51, 0x78, CMD, 0x00, LEN_LO, LEN_HI, ...PAYLOAD, CRC8, 0xFF]`.
class CatPrinterProtocol {
  static const int printWidthPx = 384;
  static const int bytesPerLine = 48; // 384 / 8

  static const int _header0 = 0x51;
  static const int _header1 = 0x78;
  static const int _footer = 0xFF;

  // Opcodes del protocolo 0x5178
  static const int cmdRetractPaper = 0xA0;
  static const int cmdFeedPaper = 0xA1;
  static const int cmdDrawBitmap = 0xA2;
  static const int cmdGetDeviceState = 0xA3;
  static const int cmdSetQuality = 0xA4;
  static const int cmdControlLattice = 0xA6;
  static const int cmdGetDeviceInfo = 0xA8;
  static const int cmdSetEnergy = 0xAF;
  static const int cmdSetSpeed = 0xBD;
  static const int cmdSetDrawingMode = 0xBE;

  static const List<int> _latticeStartPayload = [
    0xAA, 0x55, 0x17, 0x38, 0x44, 0x5F, 0x5F, 0x5F, 0x44, 0x38, 0x2C,
  ];

  static const List<int> _latticeEndPayload = [
    0xAA, 0x55, 0x17, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x17,
  ];

  /// Tabla precalculada CRC-8 (polinomio 0x07, valor inicial 0x00).
  static final Uint8List _crc8Table = _buildCrc8Table();

  static Uint8List _buildCrc8Table() {
    final table = Uint8List(256);
    for (int i = 0; i < 256; i++) {
      int crc = i;
      for (int bit = 0; bit < 8; bit++) {
        crc = (crc & 0x80) != 0 ? ((crc << 1) ^ 0x07) & 0xFF : (crc << 1) & 0xFF;
      }
      table[i] = crc;
    }
    return table;
  }

  /// Calcula el checksum CRC-8 sobre un bloque de datos (polinomio 0x07).
  static int computeCrc8(List<int> data) {
    int crc = 0;
    for (int i = 0; i < data.length; i++) {
      crc = _crc8Table[(crc ^ data[i]) & 0xFF];
    }
    return crc;
  }

  /// Construye una trama binaria completa del protocolo `0x5178`.
  static Uint8List buildPacket(int command, List<int> payload) {
    final len = payload.length;
    final packet = Uint8List(8 + len);
    packet[0] = _header0;
    packet[1] = _header1;
    packet[2] = command & 0xFF;
    packet[3] = 0x00;
    packet[4] = len & 0xFF;
    packet[5] = (len >> 8) & 0xFF;
    for (int i = 0; i < len; i++) {
      packet[6 + i] = payload[i] & 0xFF;
    }
    packet[6 + len] = computeCrc8(payload);
    packet[7 + len] = _footer;
    return packet;
  }

  /// Consulta estado del dispositivo (`0xA3`).
  static Uint8List getDeviceStatePacket() => buildPacket(cmdGetDeviceState, const [0x00]);

  /// Configura calidad de impresión (`0xA4`). Valor estándar: `0x33`.
  static Uint8List setQualityPacket({int quality = 0x33}) =>
      buildPacket(cmdSetQuality, [quality & 0xFF]);

  /// Configura velocidad de arrastre del motor (`0xBD`).
  static Uint8List setSpeedPacket({int speed = 0x19}) =>
      buildPacket(cmdSetSpeed, [speed & 0xFF]);

  /// Configura el modo de dibujo (`0xBE`): `0x00` = imagen/mapa de bits, `0x01` = texto.
  static Uint8List setDrawingModePacket({int mode = 0x00}) =>
      buildPacket(cmdSetDrawingMode, [mode & 0xFF]);

  /// Configura energía térmica del cabezal (`0xAF`) en rango `0x0000`–`0xFFFF` (little-endian).
  static Uint8List setEnergyPacket(CatPrinterEnergy energy) {
    final int value;
    switch (energy) {
      case CatPrinterEnergy.light:
        value = 0x2EE0; // 12,000 - impresión suave y rápida
      case CatPrinterEnergy.medium:
        value = 0x5DC0; // 24,000 - contraste equilibrado para texto y barras
      case CatPrinterEnergy.dark:
        value = 0x9C40; // 40,000 - quemado intenso
    }
    return buildPacket(cmdSetEnergy, [value & 0xFF, (value >> 8) & 0xFF]);
  }

  /// Convierte cadena de configuración (`'light'`, `'medium'`, `'dark'`) a enum.
  static CatPrinterEnergy parseEnergy(String raw) {
    switch (raw.toLowerCase().trim()) {
      case 'light':
        return CatPrinterEnergy.light;
      case 'dark':
        return CatPrinterEnergy.dark;
      default:
        return CatPrinterEnergy.medium;
    }
  }

  /// Secuencia de inicio de matriz térmica (`0xA6`).
  static Uint8List latticeStartPacket() => buildPacket(cmdControlLattice, _latticeStartPayload);

  /// Secuencia de cierre de matriz térmica (`0xA6`).
  static Uint8List latticeEndPacket() => buildPacket(cmdControlLattice, _latticeEndPayload);

  /// Avanza el papel térmico hacia adelante (`0xA1`, 2 bytes little-endian).
  static Uint8List feedPaperPacket(int steps) {
    final clamped = steps.clamp(1, 0xFFFF);
    return buildPacket(cmdFeedPaper, [clamped & 0xFF, (clamped >> 8) & 0xFF]);
  }

  /// Empaqueta una fila monocromática de 48 bytes (`0xA2`).
  static Uint8List drawBitmapRowPacket(Uint8List rowBytes) {
    if (rowBytes.length != bytesPerLine) {
      throw ArgumentError('Cada fila debe tener exactamente $bytesPerLine bytes (recibido: ${rowBytes.length})');
    }
    return buildPacket(cmdDrawBitmap, rowBytes);
  }

  /// Convierte un buffer RGBA (4 bytes/píxel) de ancho [width] (384 px) y alto [height]
  /// en filas monocromáticas empaquetadas (48 bytes/fila, orden LSB-first: bit 0 = izquierda).
  ///
  /// - [ditherStartY]..[ditherEndY]: rango vertical opcional (p. ej. logo fotográfico) donde aplicar
  ///   Floyd-Steinberg dithering; fuera de ese rango se aplica umbral nítido para mantener
  ///   textos, bordes y códigos de barras perfectamente definidos a 203 DPI.
  static List<Uint8List> rgbaToMonochromeRows({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
    int threshold = 155,
    int? ditherStartY,
    int? ditherEndY,
  }) {
    if (width != printWidthPx) {
      throw ArgumentError('El ancho de imagen para Cat Printer debe ser $printWidthPx px (recibido: $width)');
    }

    // 1. Extraer luminancia (0 = negro, 255 = blanco) componiendo alfa sobre fondo blanco
    final luma = Float32List(width * height);
    for (int i = 0; i < width * height; i++) {
      final idx = i * 4;
      if (idx + 3 >= rgbaBytes.length) {
        luma[i] = 255.0;
        continue;
      }
      final r = rgbaBytes[idx];
      final g = rgbaBytes[idx + 1];
      final b = rgbaBytes[idx + 2];
      final a = rgbaBytes[idx + 3];
      if (a == 0) {
        luma[i] = 255.0;
      } else if (a == 255) {
        luma[i] = (r * 0.299) + (g * 0.587) + (b * 0.114);
      } else {
        final raw = (r * 0.299) + (g * 0.587) + (b * 0.114);
        final alpha = a / 255.0;
        luma[i] = (raw * alpha) + (255.0 * (1.0 - alpha));
      }
    }

    // 2. Aplicar Floyd-Steinberg únicamente en la banda fotográfica (si existe)
    if (ditherStartY != null && ditherEndY != null && ditherEndY > ditherStartY) {
      final yStart = ditherStartY.clamp(0, height - 1);
      final yEnd = ditherEndY.clamp(0, height);
      for (int y = yStart; y < yEnd; y++) {
        for (int x = 0; x < width; x++) {
          final pIdx = y * width + x;
          final oldVal = luma[pIdx];
          final newVal = oldVal < 128.0 ? 0.0 : 255.0;
          luma[pIdx] = newVal;
          final err = oldVal - newVal;

          if (x + 1 < width) {
            luma[pIdx + 1] = (luma[pIdx + 1] + err * (7.0 / 16.0)).clamp(0.0, 255.0);
          }
          if (y + 1 < yEnd) {
            final nextRow = (y + 1) * width;
            if (x - 1 >= 0) {
              luma[nextRow + x - 1] = (luma[nextRow + x - 1] + err * (3.0 / 16.0)).clamp(0.0, 255.0);
            }
            luma[nextRow + x] = (luma[nextRow + x] + err * (5.0 / 16.0)).clamp(0.0, 255.0);
            if (x + 1 < width) {
              luma[nextRow + x + 1] = (luma[nextRow + x + 1] + err * (1.0 / 16.0)).clamp(0.0, 255.0);
            }
          }
        }
      }
    }

    // 3. Empaquetar a 48 bytes/fila con orden LSB-first (1 = negro, 0 = blanco)
    final rows = List<Uint8List>.generate(height, (y) {
      final row = Uint8List(bytesPerLine);
      final rowOffset = y * width;
      final useDitherThreshold =
          ditherStartY != null && ditherEndY != null && y >= ditherStartY && y < ditherEndY;
      final activeThreshold = useDitherThreshold ? 128 : threshold;

      for (int byteIdx = 0; byteIdx < bytesPerLine; byteIdx++) {
        int packed = 0;
        final baseX = byteIdx * 8;
        for (int bit = 0; bit < 8; bit++) {
          if (luma[rowOffset + baseX + bit] < activeThreshold) {
            packed |= (1 << bit); // LSB-first
          }
        }
        row[byteIdx] = packed;
      }
      return row;
    });

    return rows;
  }

  /// Verifica si una fila empaquetada de 48 bytes es completamente blanca (todos ceros).
  static bool isBlankRow(Uint8List rowBytes) {
    for (int i = 0; i < rowBytes.length; i++) {
      if (rowBytes[i] != 0) return false;
    }
    return true;
  }

  /// Codifica una lista de filas monocromáticas (48 bytes cada una) en el flujo completo
  /// de paquetes `0x5178` listo para transmitir por BLE a `0xAE01`.
  ///
  /// Optimización: colapsa bloques de >= 4 filas blancas consecutivas en comandos `feedPaper` (`0xA1`)
  /// para acelerar la transmisión BLE y evitar calentar innecesariamente el cabezal.
  static Uint8List encodeMonochromeRowsToPrintStream({
    required List<Uint8List> rows,
    CatPrinterEnergy energy = CatPrinterEnergy.medium,
    int feedStepsAfter = 110,
    int quality = 0x33,
  }) {
    final builder = BytesBuilder(copy: false);

    // 1. Secuencia de inicialización del cabezal y parámetros de impresión
    builder.add(getDeviceStatePacket());
    builder.add(setQualityPacket(quality: quality));
    builder.add(setSpeedPacket(speed: 0x19));
    builder.add(setEnergyPacket(energy));
    builder.add(setDrawingModePacket(mode: 0x00));
    builder.add(latticeStartPacket());

    // 2. Filas de mapa de bits con salto inteligente de zonas blancas extensas
    int y = 0;
    while (y < rows.length) {
      if (isBlankRow(rows[y])) {
        int blankCount = 0;
        while (y + blankCount < rows.length && isBlankRow(rows[y + blankCount])) {
          blankCount++;
        }
        if (blankCount >= 4) {
          // ~1 paso de motor por línea vertical de píxel
          builder.add(feedPaperPacket(blankCount));
          y += blankCount;
          continue;
        }
      }
      builder.add(drawBitmapRowPacket(rows[y]));
      y++;
    }

    // 3. Avance final de papel para rasgado limpio y cierre de matriz
    if (feedStepsAfter > 0) {
      builder.add(setSpeedPacket(speed: 0x08));
      builder.add(feedPaperPacket(feedStepsAfter));
    }
    builder.add(latticeEndPacket());

    return builder.toBytes();
  }
}

