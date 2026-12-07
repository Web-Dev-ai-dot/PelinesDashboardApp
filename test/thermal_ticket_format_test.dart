import 'package:flutter_test/flutter_test.dart';
import 'package:pelines_admin_app/features/orders/models/order_models.dart';
import 'package:pelines_admin_app/features/printing/application/esc_pos_ticket_renderer.dart';
import 'package:pelines_admin_app/features/printing/application/ticket_builder.dart';

import 'order_test_data.dart';

void main() {
  const builder = TicketBuilder();
  for (final profile in EscPosPaperProfile.values) {
    final renderer = EscPosTicketRenderer(profile: profile);

    test(
      '${profile.name}: long raster stream preserves geometry and content',
      () {
        const customer = 'María Alejandra Fernández del Río y Castañeda';
        const number = 'DEMO-IDENTIFICADOR-MUY-LARGO-4039';
        const item = 'Tortilla de champiñón con verduras al carbón';
        final runs = <ThermalTextRun>[];
        final bytes = renderer.render(
          builder.build(
            OrderDetail.fromJson(
              orderJson()..addAll({
                'orderNumber': number,
                'contactName': customer,
                'contactPhone': '+1 (503) 555-0147 ext. 123456789',
                'location': {'name': 'Sucursal ficticia'},
                'createdAt': '2026-11-26T00:59:00Z',
                'notes': 'Incluir cubiertos y servilletas. ' * 25,
                'discountCode': 'PRUEBA',
                'discountCents': 200,
                'items': List.generate(
                  34,
                  (index) => {
                    'id': '$index',
                    'productName': item,
                    'quantity': 2,
                    'unitPriceCents': 600,
                    'lineTotalCents': 1200,
                    'notes': 'Sin cebolla, salsa aparte.',
                    'modifiers': [
                      {
                        'id': 'extra',
                        'groupName': 'Extras',
                        'optionName': 'Piña',
                        'priceDeltaCents': 100,
                      },
                    ],
                  },
                ),
              }),
            ),
          ),
          onText: runs.add,
        );
        final paper = _Raster.read(bytes, profile.dots);
        expect(paper.blocks, greaterThan(30));
        final text = runs.map((run) => run.text).join(' ');
        expect(text, contains('Placed Nov 25, 4:59 PM'));
        expect(text, contains('Piña (+\$1.00)'));
        expect(text, contains('pelinesmexicanrestaurant.com'));
        expect(text, contains('P A G A D O'));
        expect(text, contains('Amount Paid'));
        final names = runs.where(
          (run) => run.reversed && run.x < profile.dots / 2,
        );
        final ids = runs.where(
          (run) => run.reversed && run.x >= profile.dots / 2,
        );
        String compact(String value) => value.replaceAll(' ', '');
        expect(compact(names.map((run) => run.text).join()), compact(customer));
        expect(ids.map((run) => run.text).join(), '#$number');
        expect(names.length, greaterThan(1));
        final firstBandRow = runs.firstWhere((run) => run.reversed).y;
        final lastBandRow = runs.lastWhere((run) => run.reversed).y;
        for (var y = firstBandRow; y <= lastBandRow; y++) {
          final edge = profile == EscPosPaperProfile.paper80 ? 36 : 19;
          expect(paper.dot(edge, y), isTrue, reason: 'Band seam at row $y');
          expect(paper.dot(edge - 1, y), isFalse);
        }
        expect(runs.where((run) => run.text == '\$12.00'), hasLength(34));
        final paidLabel = runs.singleWhere((run) => run.text == 'Amount Paid');
        final paidValue = runs.singleWhere(
          (run) => run.y == paidLabel.y && run != paidLabel,
        );
        final right = paidValue.x + paidValue.width;
        for (final run in runs) {
          expect(run.x, greaterThanOrEqualTo(0));
          expect(run.x + run.width, lessThanOrEqualTo(profile.dots));
          expect(run.y + run.size, lessThan(paper.height));
          if (run.text == '\$12.00') expect(run.x + run.width, right);
        }
        final stamp = runs.singleWhere((run) => run.text == 'P A I D');
        final contentWidth =
            profile.dots - (profile == EscPosPaperProfile.paper80 ? 72 : 38);
        final box = (contentWidth * .33).round();
        expect(paper.dot((profile.dots - box) ~/ 2, stamp.y - 7), isTrue);
        expect(paper.dot((profile.dots - box) ~/ 2 - 1, stamp.y - 7), isFalse);
        expect(bytes.length, lessThan(800000));
      },
    );

    test(
      '${profile.name}: payment and Pacific modality are rendered accurately',
      () {
        String render(Map<String, dynamic> data) {
          final runs = <ThermalTextRun>[];
          renderer.render(
            builder.build(OrderDetail.fromJson(data)),
            onText: runs.add,
          );
          return runs.map((run) => run.text).join(' ');
        }

        final pickup = render(
          orderJson()..['scheduledFor'] = '2026-11-01T08:30:00Z',
        );
        expect(pickup, contains('Pickup Nov 1, 1:30 AM PDT'));
        final catering = render(
          orderJson(fulfillment: 'delivery')..addAll({
            'orderType': 'catering',
            'scheduledFor': '2026-11-01T09:30:00Z',
            'eventDetails': {'eventName': 'Comida de ensayo', 'attendees': 35},
            'deliveryAddress': {
              'line1': '123 Calle Ficticia',
              'city': 'Ciudad Ejemplo',
            },
          }),
        );
        expect(catering, contains('CATERING DELIVERY ORDER'));
        expect(catering, contains('Delivery / Event Nov 1, 1:30 AM PST'));
        expect(catering, contains('Event: Comida de ensayo Attendees: 35'));
        final refunded = render(orderJson(payment: 'refunded'));
        expect(refunded, contains('REFUNDED / REEMBOLSADO'));
        expect(refunded, isNot(contains('P A I D')));
        expect(refunded, isNot(contains('Amount Paid')));
        final unpaid = render(
          orderJson(payment: 'unpaid')..['contactPhone'] = '',
        );
        expect(unpaid, contains('Total \$11.00 Payment: unpaid'));
        expect(unpaid, isNot(contains('Phone Number:')));
        expect(unpaid, isNot(contains('P A G A D O')));
      },
    );
  }

  test('Test Print totals already include the modifier adjustment', () {
    final ticket = builder.buildTest(
      id: 'test-fixture',
      placedAt: DateTime.utc(2026, 11, 26),
      printerLabel: 'Epson TM-m30II',
      simulated: false,
    );
    final first = ticket.items.first;
    expect(
      first.lineTotalCents,
      first.quantity *
          (first.baseUnitPriceCents +
              first.modifiers.single.priceAdjustmentCents),
    );
    final totals = ticket.totals;
    expect(
      totals.subtotalCents +
          totals.serviceFeeCents +
          totals.tipCents -
          totals.discountCents,
      totals.totalCents,
    );
    expect(totals.amountPaidCents, 1420);
    final runs = <ThermalTextRun>[];
    const EscPosTicketRenderer().render(ticket, onText: runs.add);
    final labels = runs.map((run) => run.text);
    expect(
      labels,
      containsAll([
        'TEST / NOT A REAL ORDER',
        'SIMULATED PAYMENT: card',
        'P A I D',
      ]),
    );
    expect(
      runs.where((run) => run.reversed).map((run) => run.y).toSet(),
      hasLength(1),
    );
  });
}

class _Raster {
  _Raster(this.stride, this.rows, this.blocks);
  final int stride;
  final List<int> rows;
  final int blocks;
  int get height => rows.length ~/ stride;

  bool dot(int x, int y) => (rows[y * stride + x ~/ 8] & (128 >> (x % 8))) != 0;

  static _Raster read(List<int> bytes, int width) {
    final stride = (width + 7) ~/ 8;
    expect(bytes.take(10), [
      27,
      64,
      29,
      80,
      203,
      203,
      29,
      87,
      width % 256,
      width ~/ 256,
    ]);
    final rows = <int>[];
    var count = 0;
    var i = 10;
    while (i < bytes.length - 7) {
      expect(bytes.sublist(i, i + 4), [29, 118, 48, 0]);
      expect(bytes.sublist(i + 4, i + 6), [stride, 0]);
      final height = bytes[i + 6] + 256 * bytes[i + 7];
      expect(height, inInclusiveRange(1, 128));
      i += 8;
      expect(i + stride * height, lessThanOrEqualTo(bytes.length - 7));
      rows.addAll(bytes.sublist(i, i + stride * height));
      i += stride * height;
      count++;
    }
    expect(bytes.sublist(i), [27, 100, 3, 29, 86, 66, 0]);
    if (width % 8 != 0) {
      for (var i = stride - 1; i < rows.length; i += stride) {
        expect(rows[i] & ((1 << (8 - width % 8)) - 1), 0);
      }
    }
    return _Raster(stride, rows, count);
  }
}
