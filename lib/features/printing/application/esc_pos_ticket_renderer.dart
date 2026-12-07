import 'dart:convert';
import 'dart:typed_data';

import 'package:intl/intl.dart';

import '../../../core/time/pelines_time.dart';
import '../../orders/models/order_models.dart';
import '../models/ticket_document.dart';
import 'thermal_glyph_data.dart';
import 'thermal_logo.dart';

/// Epson TM-m30II printable widths at 203 dpi.
enum EscPosPaperProfile {
  paper80(576),
  paper58(420);

  const EscPosPaperProfile(this.dots);
  final int dots;
}

class TicketEncodingException implements Exception {
  const TicketEncodingException();
}

/// Epson page 16 (Windows-1252). Unsupported Unicode or printer control
/// characters fail the entire render before a socket is opened.
Uint8List encodePrinterText(String text) {
  const extended = <int, int>{
    0x20ac: 0x80,
    0x201a: 0x82,
    0x0192: 0x83,
    0x201e: 0x84,
    0x2026: 0x85,
    0x2020: 0x86,
    0x2021: 0x87,
    0x02c6: 0x88,
    0x2030: 0x89,
    0x0160: 0x8a,
    0x2039: 0x8b,
    0x0152: 0x8c,
    0x017d: 0x8e,
    0x2018: 0x91,
    0x2019: 0x92,
    0x201c: 0x93,
    0x201d: 0x94,
    0x2022: 0x95,
    0x2013: 0x96,
    0x2014: 0x97,
    0x02dc: 0x98,
    0x2122: 0x99,
    0x0161: 0x9a,
    0x203a: 0x9b,
    0x0153: 0x9c,
    0x017e: 0x9e,
    0x0178: 0x9f,
  };
  var normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  const composed = {
    'a\u0301': 'á',
    'e\u0301': 'é',
    'i\u0301': 'í',
    'o\u0301': 'ó',
    'u\u0301': 'ú',
    'n\u0303': 'ñ',
    'u\u0308': 'ü',
    'A\u0301': 'Á',
    'E\u0301': 'É',
    'I\u0301': 'Í',
    'O\u0301': 'Ó',
    'U\u0301': 'Ú',
    'N\u0303': 'Ñ',
    'U\u0308': 'Ü',
  };
  for (final entry in composed.entries) {
    normalized = normalized.replaceAll(entry.key, entry.value);
  }
  return Uint8List.fromList(
    normalized.runes.map((rune) {
      if (rune == 10 ||
          (rune >= 32 && rune <= 126) ||
          (rune >= 160 && rune <= 255)) {
        return rune;
      }
      final byte = extended[rune];
      if (byte == null) throw const TicketEncodingException();
      return byte;
    }).toList(),
  );
}

/// A text run as positioned by the raster compositor, in printer dots.
typedef ThermalTextRun = ({
  String text,
  int x,
  int y,
  int width,
  int size,
  bool bold,
  bool reversed,
});

class EscPosTicketRenderer {
  const EscPosTicketRenderer({this.profile = EscPosPaperProfile.paper80});
  final EscPosPaperProfile profile;
  static final _logo = base64Decode(thermalLogoBase64);
  static final _narrowLogo = base64Decode(thermalLogoNarrowBase64);

  Uint8List render(
    TicketDocument ticket, {
    void Function(ThermalTextRun)? onText,
  }) {
    final wide = profile == EscPosPaperProfile.paper80;
    final paper = _RasterPaper(profile.dots);
    final margin = wide ? 36 : 19;
    final width = profile.dots - 2 * margin;
    final right = margin + width;
    final body = _Face.get(wide ? 23 : 21);
    final small = _Face.get(wide ? 21 : 18);
    final itemFace = _Face.get(wide ? 28 : 24, bold: true);
    final strong = _Face.get(wide ? 32 : 28, bold: true);
    final title = _Face.get(wide ? 28 : 24, bold: true);
    final header = _Face.get(wide ? 24 : 21, bold: true);
    final bandFace = _Face.get(wide ? 32 : 28, bold: true);
    final idFace = _Face.get(wide ? 28 : 24, bold: true);

    void space(int height) => paper.rows(height, () {});

    void draw(
      _Face face,
      List<int> bytes,
      int x,
      int y,
      int baseline, {
      bool reverse = false,
    }) {
      if (bytes.isEmpty) return;
      onText?.call((
        text: String.fromCharCodes(bytes.map(_unicode)),
        x: x,
        y: paper.position + y,
        width: face.measure(bytes),
        size: face.size,
        bold: face.bold,
        reversed: reverse,
      ));
      for (final byte in bytes) {
        final glyph = face.glyphs[byte - 32];
        paper.bitmap(
          glyph.data,
          glyph.width,
          glyph.height,
          x + glyph.left,
          y + baseline + glyph.top,
          black: !reverse,
        );
        x += glyph.advance;
      }
    }

    void line(String text, _Face face, {bool center = false, int indent = 0}) {
      for (final row in face.wrap(encodePrinterText(text), width - indent)) {
        final x = center
            ? margin + (width - face.measure(row)) ~/ 2
            : margin + indent;
        paper.rows(face.lineHeight, () => draw(face, row, x, 0, face.baseline));
      }
    }

    void pair(String label, String amount, _Face face) {
      final amountBytes = encodePrinterText(amount);
      final amountWidth = face.measure(amountBytes);
      final room = width - amountWidth - 12;
      final labelBytes = encodePrinterText(label);
      if (room < width ~/ 3) {
        line(label, face);
        for (final row in face.wrap(amountBytes, width)) {
          paper.rows(
            face.lineHeight,
            () => draw(face, row, right - face.measure(row), 0, face.baseline),
          );
        }
        return;
      }
      final rows = face.wrap(labelBytes, width, firstWidth: room).iterator;
      rows.moveNext();
      paper.rows(face.lineHeight, () {
        draw(face, rows.current, margin, 0, face.baseline);
        draw(face, amountBytes, right - amountWidth, 0, face.baseline);
      });
      while (rows.moveNext()) {
        paper.rows(
          face.lineHeight,
          () => draw(face, rows.current, margin, 0, face.baseline),
        );
      }
    }

    void rule({bool dashed = false}) {
      final pad = dashed ? 7 : 9;
      final thick = dashed ? 1 : 2;
      paper.rows(pad * 2 + thick, () {
        for (var x = margin; x < right; x++) {
          if (dashed && (x - margin) % 10 >= 6) continue;
          for (var y = pad; y < pad + thick; y++) {
            paper.dot(x, y, true);
          }
        }
      });
    }

    void band(String customer, String number) {
      final pad = wide ? 18 : 13;
      final numberWidth = (width * .43).floor() - pad;
      final leftWidth = width - numberWidth - 3 * pad;
      final names = bandFace
          .wrap(encodePrinterText(customer), leftWidth)
          .toList();
      final ids = idFace.wrap(encodePrinterText(number), numberWidth).toList();
      // Use one common row pitch so each raster slice ends between text rows.
      final rowHeight = bandFace.lineHeight;
      final count = names.length > ids.length ? names.length : ids.length;
      final idStart = (count - ids.length) ~/ 2;
      void fill(int height) => paper.rect(margin, 0, width, height);
      paper.rows(pad, () => fill(pad));
      for (var index = 0; index < count; index++) {
        paper.rows(rowHeight, () {
          fill(rowHeight);
          if (index < names.length) {
            draw(
              bandFace,
              names[index],
              margin + pad,
              0,
              bandFace.baseline,
              reverse: true,
            );
          }
          final idRow = index - idStart;
          if (idRow >= 0 && idRow < ids.length) {
            final row = ids[idRow];
            draw(
              idFace,
              row,
              right - pad - idFace.measure(row),
              0,
              (rowHeight - idFace.lineHeight) ~/ 2 + idFace.baseline,
              reverse: true,
            );
          }
        });
      }
      paper.rows(pad, () => fill(pad));
    }

    String money(int cents) =>
        '${cents < 0 ? '-' : ''}\$${cents.abs() ~/ 100}.${(cents.abs() % 100).toString().padLeft(2, '0')}';
    void amount(String name, int cents) => pair(name, money(cents), body);
    void optional(String name, int cents) {
      if (cents != 0) amount(name, cents);
    }

    final placed = PelinesTime.inPacific(ticket.placedAt);
    String date(DateTime value, {bool zone = false}) {
      final pacific = PelinesTime.inPacific(value);
      final pattern = pacific.year == placed.year
          ? 'MMM d, h:mm a'
          : 'MMM d, yyyy, h:mm a';
      final label = DateFormat(pattern, 'en_US').format(pacific);
      return zone ? '$label ${pacific.timeZoneName}' : label;
    }

    space(12);
    final logo = wide ? _logo : _narrowLogo;
    final logoStride = wide
        ? thermalLogoWidthBytes
        : thermalLogoNarrowWidthBytes;
    final logoHeight = wide ? thermalLogoHeight : thermalLogoNarrowHeight;
    final logoWidth = logoStride * 8;
    for (var start = 0; start < logoHeight; start += 64) {
      final height = (logoHeight - start).clamp(0, 64);
      final pixels = Uint8List.sublistView(
        logo,
        start * logoStride,
        (start + height) * logoStride,
      );
      paper.rows(
        height,
        () => paper.bitmap(
          pixels,
          logoWidth,
          height,
          (profile.dots - logoWidth) ~/ 2,
          0,
        ),
      );
    }
    space(5);
    line('PELINES TEQUILA & MEZCAL', header, center: true);
    final location = ticket.locationName?.trim() ?? '';
    if (location.isNotEmpty) line(location, body, center: true);
    rule();

    final catering = ticket.orderType == OrderType.catering;
    final fulfillment = switch (ticket.fulfillmentType) {
      FulfillmentType.pickup => 'Pickup',
      FulfillmentType.delivery => 'Delivery',
      FulfillmentType.unknown => null,
    };
    if (ticket.isTest) line('TEST / NOT A REAL ORDER', header, center: true);
    if (catering) line('CATERING', header, center: true);
    line(
      switch (fulfillment) {
        'Pickup' => 'TO-GO ORDER',
        'Delivery' => 'DELIVERY ORDER',
        _ => 'ORDER',
      },
      title,
      center: true,
    );
    space(8);
    final number = ticket.orderNumber.startsWith('#')
        ? ticket.orderNumber
        : '#${ticket.orderNumber}';
    band(ticket.customerName, number);
    space(11);

    final scheduled = ticket.scheduledFor;
    if (catering) {
      line([fulfillment, 'Event'].nonNulls.join(' / '), header, center: true);
      line(
        scheduled == null
            ? 'Event time unavailable'
            : date(scheduled, zone: true),
        strong,
        center: true,
      );
    } else {
      line(
        [
          fulfillment,
          scheduled == null ? 'ASAP' : date(scheduled, zone: true),
        ].nonNulls.join(' '),
        strong,
        center: true,
      );
    }
    if (ticket.phone.trim().isNotEmpty) {
      line('Phone Number: ${ticket.phone}', body, center: true);
    }
    line('Placed ${date(ticket.placedAt)}', small, center: true);

    final address = [
      for (final key in ['line1', 'line2', 'city', 'state', 'zip'])
        if (_textField(ticket.deliveryAddress, key) case final String value)
          value,
    ];
    if (address.isNotEmpty) line('Deliver to: ${address.join(', ')}', body);
    if (catering) {
      if (_textField(ticket.eventDetails, 'eventName') case final String name) {
        line('Event: $name', body);
      }
      if (ticket.eventDetails?['attendees'] case final num count) {
        line('Attendees: $count', body);
      }
    }

    rule(dashed: true);
    for (final (index, item) in ticket.items.indexed) {
      if (index > 0) space(7);
      pair(
        '${item.quantity} × ${item.name}',
        money(item.lineTotalCents),
        itemFace,
      );
      for (final modifier in item.modifiers) {
        final cents = modifier.priceAdjustmentCents;
        final adjustment = cents == 0
            ? ''
            : ' (${cents > 0 ? '+' : ''}${money(cents)})';
        line(
          '+ ${modifier.groupName}: ${modifier.optionName}$adjustment',
          small,
          indent: 13,
        );
      }
      if (item.instructions?.trim() case final String instructions
          when instructions.isNotEmpty) {
        line('Instructions: $instructions', small, indent: 13);
      }
    }
    if (ticket.notes?.trim() case final String notes when notes.isNotEmpty) {
      rule(dashed: true);
      line('NOTE', header);
      line(notes, body);
    }

    rule(dashed: true);
    final totals = ticket.totals;
    amount('Subtotal', totals.subtotalCents);
    optional('Pelines Service Fee', totals.serviceFeeCents);
    optional('Delivery Fee', totals.deliveryFeeCents);
    optional('Tip', totals.tipCents);
    final discountCode = ticket.discountCode?.trim() ?? '';
    if (totals.discountCents != 0 || discountCode.isNotEmpty) {
      amount(
        discountCode.isEmpty ? 'Discount' : 'Discount ($discountCode)',
        -totals.discountCents,
      );
    }
    optional('Tax', totals.taxCents);
    rule();

    final paid = ticket.payment == PaymentStatus.paid;
    if (paid && totals.amountPaidCents != null) {
      pair('Amount Paid', money(totals.amountPaidCents!), strong);
    } else {
      pair('Total', money(totals.totalCents), strong);
      line('Payment: ${ticket.payment.name}', small, center: true);
    }
    final brand = ticket.cardBrand?.trim() ?? '';
    final digits = ticket.cardLast4?.trim() ?? '';
    final last4 = RegExp(r'^[0-9]{4}$').hasMatch(digits) ? digits : '';
    if (!ticket.isTest && (brand.isNotEmpty || last4.isNotEmpty)) {
      line(
        [
          if (paid) 'Paid with',
          brand.isEmpty ? 'card' : brand,
          if (last4.isNotEmpty) 'ending in $last4',
        ].join(' '),
        small,
        center: true,
      );
    }
    if (ticket.payment == PaymentStatus.refunded) {
      line('REFUNDED / REEMBOLSADO', header, center: true);
    }
    if (paid) {
      if (ticket.isTest) line('SIMULATED PAYMENT: card', header, center: true);
      space(7);
      final label = encodePrinterText('P A I D');
      final stampWidth = (width * .33).round();
      final x = (profile.dots - stampWidth) ~/ 2;
      final stampHeight = title.lineHeight + 14;
      paper.rows(stampHeight, () {
        paper.rect(x, 0, stampWidth, 2);
        paper.rect(x, stampHeight - 2, stampWidth, 2);
        paper.rect(x, 2, 2, stampHeight - 4);
        paper.rect(x + stampWidth - 2, 2, 2, stampHeight - 4);
        draw(
          title,
          label,
          (profile.dots - title.measure(label)) ~/ 2,
          7,
          title.baseline,
        );
      });
      space(3);
      line('P A G A D O', header, center: true);
    }

    rule();
    line('Thank you for ordering from', small, center: true);
    line('Pelines Tequila & Mezcal', small, center: true);
    line('pelinesmexicanrestaurant.com', small, center: true);
    return paper.finish();
  }
}

String? _textField(Map<String, dynamic>? fields, String key) {
  final value = fields?[key];
  return value is String && value.trim().isNotEmpty ? value.trim() : null;
}

// The same Win-1252 mapping used to validate incoming text is used for traces.
int _unicode(int byte) => byte < 128 || byte >= 160
    ? byte
    : const [
        0x20ac,
        0,
        0x201a,
        0x0192,
        0x201e,
        0x2026,
        0x2020,
        0x2021,
        0x02c6,
        0x2030,
        0x0160,
        0x2039,
        0x0152,
        0,
        0x017d,
        0,
        0,
        0x2018,
        0x2019,
        0x201c,
        0x201d,
        0x2022,
        0x2013,
        0x2014,
        0x02dc,
        0x2122,
        0x0161,
        0x203a,
        0x0153,
        0,
        0x017e,
        0x0178,
      ][byte - 128];

typedef _Glyph = ({
  int advance,
  int left,
  int top,
  int width,
  int height,
  Uint8List data,
});

class _Face {
  _Face(this.size, this.bold)
    : glyphs = _decode(thermalGlyphData[(size, bold ? 700 : 400)]!);

  final int size;
  final bool bold;
  final List<_Glyph> glyphs;
  int get baseline => size;
  int get lineHeight => (size * 1.38).round();

  static final _cache = <(int, bool), _Face>{};
  static _Face get(int size, {bool bold = false}) =>
      _cache.putIfAbsent((size, bold), () => _Face(size, bold));

  static List<_Glyph> _decode(String encoded) {
    final data = base64Decode(encoded);
    var offset = 0;
    int signed(int value) => value < 128 ? value : value - 256;
    return List.generate(224, (_) {
      final advance = data[offset++];
      final left = signed(data[offset++]);
      final top = signed(data[offset++]);
      final width = data[offset++];
      final height = data[offset++];
      final start = offset;
      offset += ((width + 7) ~/ 8) * height;
      return (
        advance: advance,
        left: left,
        top: top,
        width: width,
        height: height,
        data: Uint8List.sublistView(data, start, offset),
      );
    });
  }

  int measure(List<int> bytes) =>
      bytes.fold(0, (width, byte) => width + glyphs[byte - 32].advance);

  Iterable<List<int>> wrap(
    List<int> bytes,
    int width, {
    int? firstWidth,
  }) sync* {
    var start = 0;
    var available = firstWidth ?? width;
    while (start < bytes.length) {
      var end = start;
      var used = 0;
      var breakAt = -1;
      while (end < bytes.length && bytes[end] != 10) {
        final byte = bytes[end];
        final advance = glyphs[byte - 32].advance;
        if (used + advance > available && end > start) break;
        if (byte == 32 && end > start) breakAt = end;
        used += advance;
        end++;
      }
      final hitWidth = end < bytes.length && bytes[end] != 10;
      if (hitWidth && bytes[end] != 32 && breakAt > start) end = breakAt;
      yield bytes.sublist(start, end);
      start = end;
      if (start < bytes.length && (bytes[start] == 10 || bytes[start] == 32)) {
        start++;
      }
      available = width;
    }
    if (bytes.isEmpty || bytes.last == 10) yield const [];
  }
}

/// At most 128 monochrome rows are staged. A drawing operation always starts
/// and finishes within one block. The adapter receives the finished byte stream.
class _RasterPaper {
  _RasterPaper(this.width)
    : stride = (width + 7) ~/ 8,
      _pixels = Uint8List(((width + 7) ~/ 8) * blockRows) {
    _output.add([27, 64, 29, 80, 203, 203]);
    _output.add([29, 87, width % 256, width ~/ 256]);
  }

  static const blockRows = 128;
  final int width;
  final int stride;
  final Uint8List _pixels;
  final _output = BytesBuilder(copy: false);
  int _used = 0;
  int _drawingHeight = 0;
  int position = 0;

  void rows(int height, void Function() painter) {
    assert(height <= blockRows);
    if (_used + height > blockRows) _flush();
    _drawingHeight = height;
    painter();
    _drawingHeight = 0;
    _used += height;
    position += height;
  }

  void dot(int x, int y, bool black) {
    if (x < 0 || x >= width || y < 0 || y >= _drawingHeight) return;
    final index = (_used + y) * stride + x ~/ 8;
    final mask = 128 >> (x % 8);
    if (black) {
      _pixels[index] |= mask;
    } else {
      _pixels[index] &= ~mask;
    }
  }

  void rect(int x, int y, int width, int height) {
    for (var row = y; row < y + height; row++) {
      for (var col = x; col < x + width; col++) {
        dot(col, row, true);
      }
    }
  }

  void bitmap(
    Uint8List data,
    int width,
    int height,
    int x,
    int y, {
    bool black = true,
  }) {
    final sourceStride = (width + 7) ~/ 8;
    for (var row = 0; row < height; row++) {
      for (var col = 0; col < width; col++) {
        if ((data[row * sourceStride + col ~/ 8] & (128 >> (col % 8))) != 0) {
          dot(x + col, y + row, black);
        }
      }
    }
  }

  void _flush() {
    if (_used == 0) return;
    _output.add([29, 118, 48, 0, stride, 0, _used, 0]);
    _output.add(
      Uint8List.fromList(Uint8List.sublistView(_pixels, 0, _used * stride)),
    );
    _pixels.fillRange(0, _used * stride, 0);
    _used = 0;
  }

  Uint8List finish() {
    _flush();
    _output.add([27, 100, 3, 29, 86, 66, 0]);
    return _output.takeBytes();
  }
}
