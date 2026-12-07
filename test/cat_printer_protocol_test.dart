import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bodego/core/services/cat_printer_bitmap_renderer.dart';
import 'package:bodego/core/services/cat_printer_protocol.dart';
import 'package:bodego/core/services/esc_pos_ticket_generator.dart';
import 'package:bodego/core/services/html_receipt_generator.dart';
import 'package:bodego/data/models/business_config.dart';
import 'package:bodego/data/models/printer_config.dart';
import 'package:bodego/data/models/sale_ticket.dart';
import 'package:bodego/data/repositories/report_repository.dart';

void main() {
  group('CatPrinterProtocol (0x5178 / PD01) Tests', () {
    test('computeCrc8 matches known latticeStart and latticeEnd checksums', () {
      const startPayload = [0xAA, 0x55, 0x17, 0x38, 0x44, 0x5F, 0x5F, 0x5F, 0x44, 0x38, 0x2C];
      const endPayload = [0xAA, 0x55, 0x17, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x17];

      expect(CatPrinterProtocol.computeCrc8(startPayload), equals(0xA1));
      expect(CatPrinterProtocol.computeCrc8(endPayload), equals(0x11));
    });

    test('latticeStartPacket and latticeEndPacket follow exact 0x5178 frame format', () {
      final start = CatPrinterProtocol.latticeStartPacket();
      expect(
        start,
        equals(Uint8List.fromList([
          0x51, 0x78, 0xA6, 0x00, 0x0B, 0x00,
          0xAA, 0x55, 0x17, 0x38, 0x44, 0x5F, 0x5F, 0x5F, 0x44, 0x38, 0x2C,
          0xA1, 0xFF,
        ])),
      );

      final end = CatPrinterProtocol.latticeEndPacket();
      expect(
        end,
        equals(Uint8List.fromList([
          0x51, 0x78, 0xA6, 0x00, 0x0B, 0x00,
          0xAA, 0x55, 0x17, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x17,
          0x11, 0xFF,
        ])),
      );
    });

    test('rgbaToMonochromeRows packs 384 pixels into 48 bytes LSB-first', () {
      // 1 fila de 384 px: todos blancos salvo x = 0, x = 2, y x = 8 (negros)
      final rgba = Uint8List(384 * 1 * 4);
      for (int i = 0; i < rgba.length; i += 4) {
        rgba[i] = 255;
        rgba[i + 1] = 255;
        rgba[i + 2] = 255;
        rgba[i + 3] = 255;
      }

      void setBlack(int x) {
        final idx = x * 4;
        rgba[idx] = 0;
        rgba[idx + 1] = 0;
        rgba[idx + 2] = 0;
        rgba[idx + 3] = 255;
      }

      setBlack(0); // byte 0, bit 0 (0x01)
      setBlack(2); // byte 0, bit 2 (0x04) => byte 0 = 0x05
      setBlack(8); // byte 1, bit 0 (0x01)

      final rows = CatPrinterProtocol.rgbaToMonochromeRows(
        rgbaBytes: rgba,
        width: 384,
        height: 1,
      );

      expect(rows.length, equals(1));
      expect(rows.first.length, equals(48));
      expect(rows.first[0], equals(0x05));
      expect(rows.first[1], equals(0x01));
      expect(rows.first.sublist(2).every((b) => b == 0), isTrue);
    });

    test('encodeMonochromeRowsToPrintStream collapses blank rows into feedPaper (0xA1)', () {
      final blackRow = Uint8List(48)..[0] = 0xFF;
      final blankRow = Uint8List(48);

      final stream = CatPrinterProtocol.encodeMonochromeRowsToPrintStream(
        rows: [
          blackRow,
          blankRow, blankRow, blankRow, blankRow, blankRow, // 5 filas blancas -> 1 comando 0xA1
          blackRow,
        ],
        energy: CatPrinterEnergy.dark,
        feedStepsAfter: 80,
      );

      // Debe incluir exactamente 2 filas 0xA2 (blackRow x2), no 7
      int drawCmdCount = 0;
      int feedCmdCount = 0;
      int i = 0;
      while (i + 7 < stream.length) {
        if (stream[i] == 0x51 && stream[i + 1] == 0x78) {
          final cmd = stream[i + 2];
          final len = stream[i + 4] | (stream[i + 5] << 8);
          if (cmd == CatPrinterProtocol.cmdDrawBitmap) drawCmdCount++;
          if (cmd == CatPrinterProtocol.cmdFeedPaper) feedCmdCount++;
          i += 8 + len;
        } else {
          i++;
        }
      }

      expect(drawCmdCount, equals(2));
      expect(feedCmdCount, equals(2)); // 1 por bloque blanco + 1 por feedStepsAfter
    });
  });

  group('PrinterConfig & ZReport Generators Tests', () {
    test('PrinterConfig serializes and restores cat_printer fields safely', () {
      const original = PrinterConfig(
        printerType: 'cat_printer',
        deviceName: 'SC03h-24CC',
        deviceAddress: 'AA:BB:CC:DD:24:CC',
        connectionType: 'ble',
        paperWidthMm: 58,
        catPrinterEnergy: 'dark',
        catPrinterFeedLines: 120,
        isConnected: true,
      );

      final restored = PrinterConfig.fromJson(original.toJson());
      expect(restored.isCatPrinter, isTrue);
      expect(restored.isThermal, isFalse);
      expect(restored.isInkjet, isFalse);
      expect(restored.isReadyToPrint, isTrue);
      expect(restored.deviceName, equals('SC03h-24CC'));
      expect(restored.catPrinterEnergy, equals('dark'));
      expect(restored.catPrinterFeedLines, equals(120));
    });

    test('ZReport generators produce non-empty ESC/POS bytes and HTML', () {
      final zReport = ZReportTicket(
        businessName: 'BODEGA PRUEBA',
        cashierName: 'Eddam',
        closureDate: DateTime(2026, 12, 6, 20, 0),
        initialCash: 50.0,
        cashSales: 120.5,
        creditSales: 30.0,
        totalSales: 150.5,
        transactionCount: 12,
        itemsSoldCount: 25,
        expectedCash: 170.5,
        countedCash: 170.5,
        difference: 0.0,
      );
      const businessConfig = BusinessConfig(businessName: 'BODEGA PRUEBA');
      const printerConfig = PrinterConfig(printerType: 'inkjet_system');

      final escBytes = EscPosTicketGenerator.generateZReportBytes(
        zReport: zReport,
        businessConfig: businessConfig,
        paperWidthMm: 58,
      );
      expect(escBytes.isNotEmpty, isTrue);

      final html = HtmlReceiptGenerator.generateZReportHtml(
        zReport: zReport,
        businessConfig: businessConfig,
        printerConfig: printerConfig,
      );
      expect(html.contains('CIERRE DE TURNO / TICKET Z'), isTrue);
      expect(html.contains('CUADRE EXACTO'), isTrue);
      expect(html.contains('S/ 150.50'), isTrue);
    });

    testWidgets('CatPrinterBitmapRenderer renders SaleTicket and ZReport to 48-byte monochrome rows', (tester) async {
      final ticket = SaleTicket(
        id: 'TKT_CAT_01',
        ticketNumber: 'TKT-0105',
        date: DateTime(2026, 12, 6, 19, 45),
        total: 21.50,
        subtotal: 21.50,
        discount: 0.0,
        isCredit: false,
        cashierName: 'Cajero',
        businessName: 'BODEGA DORUCK',
        items: [
          SaleTicketItem(
            productId: 1,
            name: 'Arroz Costeño 1kg',
            quantity: 2,
            unitPrice: 5.50,
            subtotal: 11.00,
          ),
          SaleTicketItem(
            productId: 2,
            name: 'Aceite Primor 1L',
            quantity: 1,
            unitPrice: 10.50,
            subtotal: 10.50,
          ),
        ],
      );
      final zReport = ZReportTicket(
        businessName: 'BODEGA DORUCK',
        cashierName: 'Cajero',
        closureDate: DateTime(2026, 12, 6, 20, 0),
        initialCash: 50.0,
        cashSales: 120.5,
        creditSales: 30.0,
        totalSales: 150.5,
        transactionCount: 12,
        itemsSoldCount: 25,
        expectedCash: 170.5,
        countedCash: 170.5,
        difference: 0.0,
      );
      const businessConfig = BusinessConfig(businessName: 'BODEGA DORUCK');

      final saleRows = await CatPrinterBitmapRenderer.renderSaleTicketToRows(
        ticket: ticket,
        businessConfig: businessConfig,
      );
      expect(saleRows.length, greaterThan(100));
      expect(saleRows.every((r) => r.length == 48), isTrue);
      expect(saleRows.any((r) => !CatPrinterProtocol.isBlankRow(r)), isTrue);

      final zRows = await CatPrinterBitmapRenderer.renderZReportToRows(
        zReport: zReport,
        businessConfig: businessConfig,
      );
      expect(zRows.length, greaterThan(100));
      expect(zRows.every((r) => r.length == 48), isTrue);
      expect(zRows.any((r) => !CatPrinterProtocol.isBlankRow(r)), isTrue);
    });
  });
}

