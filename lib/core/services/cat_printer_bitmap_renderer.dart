import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:bodego/core/services/cat_printer_protocol.dart';
import 'package:bodego/data/models/business_config.dart';
import 'package:bodego/data/models/sale_ticket.dart';
import 'package:bodego/data/repositories/report_repository.dart';

/// Renderizador de Comprobantes de Venta y Cierres de Caja (Ticket Z) a mapa de bits
/// monocromático de 384 px de ancho (203 DPI), optimizado para mini impresoras térmicas BLE
/// ("Cat Printer": SC03h, GB01, GB02, GT01, MX06).
class CatPrinterBitmapRenderer {
  static const int widthPx = CatPrinterProtocol.printWidthPx; // 384
  static const double _leftMargin = 8.0;
  static const double _rightMargin = 376.0;
  static const double _centerX = 192.0;
  static const double _contentWidth = _rightMargin - _leftMargin; // 368.0

  /// Renderiza un [SaleTicket] completo y devuelve las filas empaquetadas (48 bytes/fila).
  static Future<List<Uint8List>> renderSaleTicketToRows({
    required SaleTicket ticket,
    required BusinessConfig businessConfig,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, widthPx.toDouble(), 6000.0),
    );

    // Fondo blanco puro
    canvas.drawRect(
      Rect.fromLTWH(0, 0, widthPx.toDouble(), 6000.0),
      Paint()..color = Colors.white,
    );

    double currentY = 8.0;
    int? ditherStartY;
    int? ditherEndY;

    // 1. Logo personalizado (con dithering) o icono vectorial nítido
    final ui.Image? customLogo = await _loadCustomLogo(businessConfig);
    if (customLogo != null) {
      ditherStartY = currentY.floor();
    }
    currentY = _drawLogoOrIcon(
      canvas: canvas,
      centerX: _centerX,
      topY: currentY,
      customImage: customLogo,
    );
    if (customLogo != null) {
      ditherEndY = currentY.ceil();
    }

    currentY += 8.0;

    // 2. Encabezado del negocio
    currentY = _drawCenteredText(
      canvas: canvas,
      text: businessConfig.businessName.toUpperCase(),
      fontSize: 22.0,
      fontWeight: FontWeight.w900,
      centerX: _centerX,
      topY: currentY,
      maxWidth: _contentWidth,
    );
    currentY += 4.0;

    final rucText = _formatRuc(businessConfig.ruc);
    if (businessConfig.showRucOnTicket && rucText.isNotEmpty) {
      currentY = _drawCenteredText(
        canvas: canvas,
        text: rucText,
        fontSize: 15.0,
        fontWeight: FontWeight.w600,
        centerX: _centerX,
        topY: currentY,
        maxWidth: _contentWidth,
      );
      currentY += 2.0;
    }

    if (businessConfig.showAddressOnTicket && businessConfig.address.trim().isNotEmpty) {
      currentY = _drawCenteredText(
        canvas: canvas,
        text: businessConfig.address.trim(),
        fontSize: 15.0,
        fontWeight: FontWeight.w500,
        centerX: _centerX,
        topY: currentY,
        maxWidth: _contentWidth,
      );
      currentY += 2.0;
    }

    final phoneText = _formatPhone(businessConfig.phone);
    if (businessConfig.showPhoneOnTicket && phoneText.isNotEmpty) {
      currentY = _drawCenteredText(
        canvas: canvas,
        text: phoneText,
        fontSize: 15.0,
        fontWeight: FontWeight.w500,
        centerX: _centerX,
        topY: currentY,
        maxWidth: _contentWidth,
      );
      currentY += 6.0;
    } else {
      currentY += 4.0;
    }

    // 3. Título y número de ticket
    currentY = _drawCenteredText(
      canvas: canvas,
      text: 'COMPROBANTE DE CAJA',
      fontSize: 16.0,
      fontWeight: FontWeight.bold,
      centerX: _centerX,
      topY: currentY,
      maxWidth: _contentWidth,
    );
    currentY += 2.0;

    currentY = _drawCenteredText(
      canvas: canvas,
      text: ticket.ticketNumber,
      fontSize: 21.0,
      fontWeight: FontWeight.w900,
      centerX: _centerX,
      topY: currentY,
      maxWidth: _contentWidth,
    );
    currentY += 10.0;

    _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
    currentY += 10.0;

    // 4. Metadatos
    final dt = ticket.date;
    final dateStr =
        '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'FECHA:',
      rightText: dateStr,
      fontSize: 15.0,
      topY: currentY,
      rightBold: true,
    );
    currentY += 4.0;

    if (ticket.cashierName.trim().isNotEmpty) {
      currentY = _drawTwoColumnRow(
        canvas: canvas,
        leftText: 'CAJERO:',
        rightText: ticket.cashierName.trim(),
        fontSize: 15.0,
        topY: currentY,
        rightBold: true,
      );
      currentY += 4.0;
    }

    if (ticket.customerName != null && ticket.customerName!.trim().isNotEmpty) {
      currentY = _drawTwoColumnRow(
        canvas: canvas,
        leftText: 'CLIENTE:',
        rightText: ticket.customerName!.trim(),
        fontSize: 15.0,
        topY: currentY,
        rightBold: true,
      );
      currentY += 4.0;
    }

    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'TIPO:',
      rightText: ticket.isCredit ? 'VENTA AL FIADO' : 'AL CONTADO',
      fontSize: 15.0,
      topY: currentY,
      rightBold: true,
    );
    currentY += 10.0;

    _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
    currentY += 10.0;

    // 5. Cabecera tabla de productos
    const colProdWidth = _contentWidth * 0.52;
    const colCantWidth = _contentWidth * 0.20;
    const colCantCenterX = _leftMargin + colProdWidth + (colCantWidth / 2);

    _drawText(
      canvas: canvas,
      text: 'PRODUCTO',
      fontSize: 15.0,
      fontWeight: FontWeight.w900,
      x: _leftMargin,
      y: currentY,
    );
    _drawCenteredText(
      canvas: canvas,
      text: 'CANT',
      fontSize: 15.0,
      fontWeight: FontWeight.w900,
      centerX: colCantCenterX,
      topY: currentY,
      maxWidth: colCantWidth,
    );
    _drawRightAlignedText(
      canvas: canvas,
      text: 'TOTAL',
      fontSize: 15.0,
      fontWeight: FontWeight.w900,
      rightX: _rightMargin,
      topY: currentY,
    );
    currentY += 22.0;

    // 6. Detalle de productos
    for (final item in ticket.items) {
      final unitStr = item.unit != 'und'
          ? '${_formatQty(item.quantity)} ${item.unit}'
          : 'x${_formatQty(item.quantity)}';

      final nameEndY = _drawText(
        canvas: canvas,
        text: item.name,
        fontSize: 16.0,
        fontWeight: FontWeight.bold,
        x: _leftMargin,
        y: currentY,
        maxWidth: colProdWidth,
      );

      _drawCenteredText(
        canvas: canvas,
        text: unitStr,
        fontSize: 15.0,
        fontWeight: FontWeight.w600,
        centerX: colCantCenterX,
        topY: currentY,
        maxWidth: colCantWidth,
      );

      _drawRightAlignedText(
        canvas: canvas,
        text: 'S/ ${item.subtotal.toStringAsFixed(2)}',
        fontSize: 16.0,
        fontWeight: FontWeight.w900,
        rightX: _rightMargin,
        topY: currentY,
      );

      currentY = nameEndY + 2.0;
      currentY = _drawText(
        canvas: canvas,
        text: 'P.U: S/ ${item.unitPrice.toStringAsFixed(2)}',
        fontSize: 14.0,
        fontWeight: FontWeight.w500,
        x: _leftMargin,
        y: currentY,
      );
      currentY += 7.0;
    }

    currentY += 4.0;
    _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
    currentY += 12.0;

    // 7. Subtotal y Descuento
    if (ticket.discount > 0) {
      currentY = _drawTwoColumnRow(
        canvas: canvas,
        leftText: 'SUBTOTAL:',
        rightText: 'S/ ${ticket.subtotal.toStringAsFixed(2)}',
        fontSize: 16.0,
        topY: currentY,
      );
      currentY += 5.0;

      currentY = _drawTwoColumnRow(
        canvas: canvas,
        leftText: 'DESCUENTO:',
        rightText: '-S/ ${ticket.discount.toStringAsFixed(2)}',
        fontSize: 16.0,
        topY: currentY,
      );
      currentY += 8.0;
      _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
      currentY += 10.0;
    }

    // Total a pagar
    _drawText(
      canvas: canvas,
      text: ticket.isCredit ? 'TOTAL A FIAR:' : 'TOTAL A PAGAR:',
      fontSize: 19.0,
      fontWeight: FontWeight.w900,
      x: _leftMargin,
      y: currentY + 2.0,
    );
    final totalEndY = _drawRightAlignedText(
      canvas: canvas,
      text: 'S/ ${ticket.total.toStringAsFixed(2)}',
      fontSize: 23.0,
      fontWeight: FontWeight.w900,
      rightX: _rightMargin,
      topY: currentY,
    );
    currentY = totalEndY + 10.0;

    _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
    currentY += 12.0;

    // 8. Desglose de fiado si aplica
    if (ticket.isCredit && ticket.previousDebt != null && ticket.newDebt != null) {
      final boxTop = currentY;
      const pad = 8.0;
      double cY = boxTop + pad;

      cY = _drawTwoColumnRow(
        canvas: canvas,
        leftText: 'Saldo Anterior:',
        rightText: 'S/ ${ticket.previousDebt!.toStringAsFixed(2)}',
        fontSize: 15.0,
        topY: cY,
        leftX: _leftMargin + pad,
        rightX: _rightMargin - pad,
      );
      cY += 4.0;
      cY = _drawTwoColumnRow(
        canvas: canvas,
        leftText: 'Fiado de Hoy:',
        rightText: '+ S/ ${ticket.total.toStringAsFixed(2)}',
        fontSize: 15.0,
        topY: cY,
        leftX: _leftMargin + pad,
        rightX: _rightMargin - pad,
        rightBold: true,
      );
      cY += 4.0;
      cY = _drawTwoColumnRow(
        canvas: canvas,
        leftText: 'NUEVA DEUDA:',
        rightText: 'S/ ${ticket.newDebt!.toStringAsFixed(2)}',
        fontSize: 16.0,
        topY: cY,
        leftX: _leftMargin + pad,
        rightX: _rightMargin - pad,
        rightBold: true,
      );
      cY += pad;

      canvas.drawRect(
        Rect.fromLTRB(_leftMargin, boxTop, _rightMargin, cY),
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );

      currentY = cY + 10.0;
      _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
      currentY += 12.0;
    }

    // 9. Pie de mensaje
    final footerMsg = businessConfig.ticketFooterMessage.trim().isNotEmpty
        ? businessConfig.ticketFooterMessage.trim()
        : '¡GRACIAS POR SU COMPRA!\nVUELVA PRONTO';
    for (final line in footerMsg.split('\n')) {
      if (line.trim().isNotEmpty) {
        currentY = _drawCenteredText(
          canvas: canvas,
          text: line.trim(),
          fontSize: 16.0,
          fontWeight: FontWeight.bold,
          centerX: _centerX,
          topY: currentY,
          maxWidth: _contentWidth,
        );
        currentY += 3.0;
      }
    }

    currentY += 10.0;

    // 10. Código de barras nítido
    if (businessConfig.showBarcodeOnTicket) {
      currentY = _drawBarcode(
        canvas: canvas,
        centerX: _centerX,
        topY: currentY,
        codeText: '* ${ticket.ticketNumber.replaceAll('-', '')} *',
      );
      currentY += 12.0;
    }

    // 11. Branding EddamCore
    if (businessConfig.showEddamCoreBranding) {
      currentY = _drawBranding(
        canvas: canvas,
        centerX: _centerX,
        topY: currentY,
      );
      currentY += 10.0;
    }

    final int finalHeight = (currentY + 12.0).ceil().clamp(64, 5800);
    final picture = recorder.endRecording();
    final image = await picture.toImage(widthPx, finalHeight);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);

    if (byteData == null) {
      throw Exception('Error generando bitmap RGBA de 384px para Cat Printer');
    }

    return CatPrinterProtocol.rgbaToMonochromeRows(
      rgbaBytes: byteData.buffer.asUint8List(),
      width: widthPx,
      height: finalHeight,
      ditherStartY: ditherStartY,
      ditherEndY: ditherEndY,
    );
  }

  /// Renderiza un [ZReportTicket] (Cierre de Turno / Ticket Z) completo a filas de 48 bytes.
  static Future<List<Uint8List>> renderZReportToRows({
    required ZReportTicket zReport,
    required BusinessConfig businessConfig,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, widthPx.toDouble(), 5000.0),
    );

    canvas.drawRect(
      Rect.fromLTWH(0, 0, widthPx.toDouble(), 5000.0),
      Paint()..color = Colors.white,
    );

    double currentY = 10.0;

    // 1. Nombre del negocio
    currentY = _drawCenteredText(
      canvas: canvas,
      text: zReport.businessName.toUpperCase(),
      fontSize: 22.0,
      fontWeight: FontWeight.w900,
      centerX: _centerX,
      topY: currentY,
      maxWidth: _contentWidth,
    );
    currentY += 6.0;

    // Badge invertido: CIERRE DE TURNO / TICKET Z
    const badgeW = 310.0;
    const badgeH = 28.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(_centerX, currentY + badgeH / 2), width: badgeW, height: badgeH),
        const Radius.circular(4),
      ),
      Paint()..color = Colors.black,
    );
    _drawCenteredText(
      canvas: canvas,
      text: 'CIERRE DE TURNO / TICKET Z',
      fontSize: 16.0,
      fontWeight: FontWeight.w900,
      centerX: _centerX,
      topY: currentY + 4.0,
      maxWidth: badgeW,
      color: Colors.white,
    );
    currentY += badgeH + 12.0;

    _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
    currentY += 10.0;

    // 2. Metadatos
    final dt = zReport.closureDate;
    final dateStr =
        '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'EMISIÓN:',
      rightText: dateStr,
      fontSize: 15.0,
      topY: currentY,
      rightBold: true,
    );
    currentY += 4.0;
    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'RESPONSABLE:',
      rightText: zReport.cashierName,
      fontSize: 15.0,
      topY: currentY,
      rightBold: true,
    );
    currentY += 10.0;

    _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
    currentY += 10.0;

    // 3. Resumen de Ventas
    currentY = _drawCenteredText(
      canvas: canvas,
      text: '--- RESUMEN DE VENTAS ---',
      fontSize: 15.0,
      fontWeight: FontWeight.w900,
      centerX: _centerX,
      topY: currentY,
      maxWidth: _contentWidth,
    );
    currentY += 8.0;

    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'Ventas Efectivo:',
      rightText: 'S/ ${zReport.cashSales.toStringAsFixed(2)}',
      fontSize: 15.0,
      topY: currentY,
    );
    currentY += 4.0;
    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'Ventas al Fiado:',
      rightText: 'S/ ${zReport.creditSales.toStringAsFixed(2)}',
      fontSize: 15.0,
      topY: currentY,
    );
    currentY += 6.0;
    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'TOTAL VENDIDO:',
      rightText: 'S/ ${zReport.totalSales.toStringAsFixed(2)}',
      fontSize: 17.0,
      topY: currentY,
      rightBold: true,
    );
    currentY += 6.0;
    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'Comprobantes:',
      rightText: '${zReport.transactionCount} tickets',
      fontSize: 15.0,
      topY: currentY,
    );
    currentY += 4.0;
    final itemsStr = zReport.itemsSoldCount % 1 == 0
        ? '${zReport.itemsSoldCount.toInt()}'
        : zReport.itemsSoldCount.toStringAsFixed(2);
    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'Productos:',
      rightText: '$itemsStr ítems',
      fontSize: 15.0,
      topY: currentY,
    );
    currentY += 10.0;

    _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
    currentY += 10.0;

    // 4. Arqueo de Efectivo
    currentY = _drawCenteredText(
      canvas: canvas,
      text: '--- ARQUEO DE EFECTIVO ---',
      fontSize: 15.0,
      fontWeight: FontWeight.w900,
      centerX: _centerX,
      topY: currentY,
      maxWidth: _contentWidth,
    );
    currentY += 8.0;

    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'Fondo Inicial:',
      rightText: 'S/ ${zReport.initialCash.toStringAsFixed(2)}',
      fontSize: 15.0,
      topY: currentY,
    );
    currentY += 4.0;
    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: '(+) Efectivo:',
      rightText: '+ S/ ${zReport.cashSales.toStringAsFixed(2)}',
      fontSize: 15.0,
      topY: currentY,
    );
    currentY += 6.0;
    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'TOTAL ESPERADO:',
      rightText: 'S/ ${zReport.expectedCash.toStringAsFixed(2)}',
      fontSize: 17.0,
      topY: currentY,
      rightBold: true,
    );
    currentY += 4.0;
    currentY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: 'FÍSICO CONTADO:',
      rightText: 'S/ ${zReport.countedCash.toStringAsFixed(2)}',
      fontSize: 17.0,
      topY: currentY,
      rightBold: true,
    );
    currentY += 10.0;

    // 5. Resultado de Cuadre
    final diff = zReport.difference;
    final isBalanced = diff.abs() < 0.01;
    final resultLabel = isBalanced
        ? 'CUADRE EXACTO:'
        : (diff > 0 ? 'SOBRANTE:' : 'FALTANTE:');
    final resultValue = 'S/ ${diff.abs().toStringAsFixed(2)}';

    final boxTop = currentY;
    const pad = 10.0;
    double rY = boxTop + pad;
    rY = _drawTwoColumnRow(
      canvas: canvas,
      leftText: resultLabel,
      rightText: resultValue,
      fontSize: 18.0,
      topY: rY,
      leftX: _leftMargin + pad,
      rightX: _rightMargin - pad,
      rightBold: true,
    );
    rY += pad;
    canvas.drawRect(
      Rect.fromLTRB(_leftMargin, boxTop, _rightMargin, rY),
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    currentY = rY + 18.0;

    _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
    currentY += 28.0;

    // 6. Firma del cajero
    canvas.drawLine(
      Offset(_centerX - 110.0, currentY),
      Offset(_centerX + 110.0, currentY),
      Paint()
        ..color = Colors.black
        ..strokeWidth = 2.0,
    );
    currentY += 6.0;
    currentY = _drawCenteredText(
      canvas: canvas,
      text: 'Firma: ${zReport.cashierName}',
      fontSize: 15.0,
      fontWeight: FontWeight.w600,
      centerX: _centerX,
      topY: currentY,
      maxWidth: _contentWidth,
    );
    currentY += 12.0;

    _drawDashedLine(canvas, _leftMargin, _rightMargin, currentY);
    currentY += 10.0;

    // 7. Pie
    currentY = _drawCenteredText(
      canvas: canvas,
      text: 'FIN DE TURNO - BODEGO POS',
      fontSize: 15.0,
      fontWeight: FontWeight.bold,
      centerX: _centerX,
      topY: currentY,
      maxWidth: _contentWidth,
    );
    currentY += 8.0;

    currentY = _drawBarcode(
      canvas: canvas,
      centerX: _centerX,
      topY: currentY,
      codeText: '* Z-${dt.year}${dt.month.toString().padLeft(2, '0')}${dt.day.toString().padLeft(2, '0')} *',
    );
    currentY += 10.0;

    if (businessConfig.showEddamCoreBranding) {
      currentY = _drawBranding(
        canvas: canvas,
        centerX: _centerX,
        topY: currentY,
      );
      currentY += 10.0;
    }

    final int finalHeight = (currentY + 12.0).ceil().clamp(64, 4800);
    final picture = recorder.endRecording();
    final image = await picture.toImage(widthPx, finalHeight);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);

    if (byteData == null) {
      throw Exception('Error generando bitmap RGBA de Ticket Z para Cat Printer');
    }

    return CatPrinterProtocol.rgbaToMonochromeRows(
      rgbaBytes: byteData.buffer.asUint8List(),
      width: widthPx,
      height: finalHeight,
    );
  }

  // ==========================================
  // HELPERS DE DIBUJO EN CANVAS (384 PX)
  // ==========================================

  static Future<ui.Image?> _loadCustomLogo(BusinessConfig businessConfig) async {
    if (businessConfig.logoType == 'file' && businessConfig.logoValue.trim().isNotEmpty) {
      final file = File(businessConfig.logoValue.trim());
      if (file.existsSync()) {
        try {
          final bytes = file.readAsBytesSync();
          final codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          return frame.image;
        } catch (_) {}
      }
    }
    return null;
  }

  static double _drawLogoOrIcon({
    required Canvas canvas,
    required double centerX,
    required double topY,
    ui.Image? customImage,
  }) {
    const double size = 64.0;
    final center = Offset(centerX, topY + (size / 2));

    if (customImage != null) {
      canvas.save();
      final clipPath = Path()..addOval(Rect.fromCircle(center: center, radius: (size / 2) - 1));
      canvas.clipPath(clipPath);
      final srcRect = Rect.fromLTWH(0, 0, customImage.width.toDouble(), customImage.height.toDouble());
      final dstRect = Rect.fromLTWH(centerX - (size / 2), topY, size, size);
      canvas.drawImageRect(customImage, srcRect, dstRect, Paint());
      canvas.restore();

      canvas.drawCircle(
        center,
        (size / 2) - 1,
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
      return topY + size;
    }

    canvas.drawCircle(
      center,
      (size / 2) - 2,
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );

    final cartPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final cartPath = Path();
    final ox = centerX - 16.0;
    final oy = topY + 17.0;
    cartPath.moveTo(ox, oy + 2);
    cartPath.lineTo(ox + 5, oy + 2);
    cartPath.lineTo(ox + 10, oy + 20);
    cartPath.lineTo(ox + 27, oy + 20);
    cartPath.lineTo(ox + 31, oy + 8);
    cartPath.lineTo(ox + 7, oy + 8);
    canvas.drawPath(cartPath, cartPaint);

    final wheelPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(ox + 13, oy + 25), 2.5, wheelPaint);
    canvas.drawCircle(Offset(ox + 25, oy + 25), 2.5, wheelPaint);

    return topY + size;
  }

  static double _drawCenteredText({
    required Canvas canvas,
    required String text,
    required double fontSize,
    required FontWeight fontWeight,
    required double centerX,
    required double topY,
    required double maxWidth,
    Color color = Colors.black,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: fontWeight,
          height: 1.15,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxWidth);

    tp.paint(canvas, Offset(centerX - (tp.width / 2), topY));
    return topY + tp.height;
  }

  static double _drawText({
    required Canvas canvas,
    required String text,
    required double fontSize,
    required FontWeight fontWeight,
    required double x,
    required double y,
    double? maxWidth,
    Color color = Colors.black,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: fontWeight,
          height: 1.15,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxWidth ?? double.infinity);

    tp.paint(canvas, Offset(x, y));
    return y + tp.height;
  }

  static double _drawRightAlignedText({
    required Canvas canvas,
    required String text,
    required double fontSize,
    required FontWeight fontWeight,
    required double rightX,
    required double topY,
    Color color = Colors.black,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: fontWeight,
          height: 1.15,
        ),
      ),
      textAlign: TextAlign.right,
      textDirection: TextDirection.ltr,
    )..layout();

    tp.paint(canvas, Offset(rightX - tp.width, topY));
    return topY + tp.height;
  }

  static double _drawTwoColumnRow({
    required Canvas canvas,
    required String leftText,
    required String rightText,
    required double fontSize,
    required double topY,
    double leftX = _leftMargin,
    double rightX = _rightMargin,
    bool rightBold = false,
  }) {
    final lTp = TextPainter(
      text: TextSpan(
        text: leftText,
        style: TextStyle(
          color: Colors.black,
          fontSize: fontSize,
          fontWeight: FontWeight.bold,
          height: 1.15,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: (rightX - leftX) * 0.52);

    final rTp = TextPainter(
      text: TextSpan(
        text: rightText,
        style: TextStyle(
          color: Colors.black,
          fontSize: fontSize,
          fontWeight: rightBold ? FontWeight.w900 : FontWeight.w600,
          height: 1.15,
        ),
      ),
      textAlign: TextAlign.right,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: (rightX - leftX) * 0.62);

    lTp.paint(canvas, Offset(leftX, topY));
    rTp.paint(canvas, Offset(rightX - rTp.width, topY));
    return topY + (lTp.height > rTp.height ? lTp.height : rTp.height);
  }

  static void _drawDashedLine(Canvas canvas, double x1, double x2, double y) {
    final paint = Paint()
      ..color = Colors.black
      ..strokeWidth = 2.0;

    const double dash = 6.0;
    const double gap = 4.0;
    double cx = x1;
    while (cx < x2) {
      canvas.drawLine(Offset(cx, y), Offset((cx + dash).clamp(x1, x2), y), paint);
      cx += dash + gap;
    }
  }

  static double _drawBarcode({
    required Canvas canvas,
    required double centerX,
    required double topY,
    required String codeText,
  }) {
    const barPattern = [
      3, 2, 4, 2, 2, 3, 5, 2, 3, 4, 2, 3, 2, 5, 3, 2, 4, 2, 3, 2, 2, 4, 3, 2, 5, 2, 3, 4, 2, 3,
    ];
    int units = 0;
    for (final w in barPattern) {
      units += w;
    }
    const double scale = 2.0; // ~182 px de ancho total, nítido a 203 DPI
    final double totalW = units * scale;
    final double startX = (centerX - (totalW / 2)).roundToDouble();
    const double barH = 40.0;

    final paint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;

    double cx = startX;
    for (int i = 0; i < barPattern.length; i++) {
      final w = barPattern[i] * scale;
      if (i % 2 == 0) {
        canvas.drawRect(Rect.fromLTWH(cx, topY, w, barH), paint);
      }
      cx += w;
    }

    return _drawCenteredText(
      canvas: canvas,
      text: codeText,
      fontSize: 14.0,
      fontWeight: FontWeight.w600,
      centerX: centerX,
      topY: topY + barH + 4.0,
      maxWidth: _contentWidth,
    );
  }

  static double _drawBranding({
    required Canvas canvas,
    required double centerX,
    required double topY,
  }) {
    const width = 340.0;
    const height = 28.0;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(centerX, topY + height / 2), width: width, height: height),
      const Radius.circular(4.0),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    _drawCenteredText(
      canvas: canvas,
      text: 'Tecnología impulsada por EddamCore',
      fontSize: 13.0,
      fontWeight: FontWeight.bold,
      centerX: centerX,
      topY: topY + 6.0,
      maxWidth: width - 8.0,
    );
    return topY + height;
  }

  static String _formatRuc(String ruc) {
    final trimmed = ruc.trim();
    if (trimmed.isEmpty) return '';
    String clean = trimmed;
    final rucRegex = RegExp(r'^RUC\s*[:\.\-]?\s*', caseSensitive: false);
    while (rucRegex.hasMatch(clean)) {
      clean = clean.replaceFirst(rucRegex, '').trim();
    }
    return 'RUC: $clean';
  }

  static String _formatPhone(String phone) {
    final trimmed = phone.trim();
    if (trimmed.isEmpty) return '';
    String clean = trimmed;
    final phoneRegex = RegExp(r'^(Tel\s*/?\s*Cel|Tel|Cel)\s*[:\.\-]?\s*', caseSensitive: false);
    while (phoneRegex.hasMatch(clean)) {
      clean = clean.replaceFirst(phoneRegex, '').trim();
    }
    return 'Tel / Cel: $clean';
  }

  static String _formatQty(double qty) {
    return (qty % 1 == 0) ? qty.toInt().toString() : qty.toStringAsFixed(2);
  }
}

