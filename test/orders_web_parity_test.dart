import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pelines_admin_app/app/l10n/admin_localizations.dart';
import 'package:pelines_admin_app/app/theme/app_theme.dart';
import 'package:pelines_admin_app/app/theme/pelines_components.dart';
import 'package:pelines_admin_app/app/theme/pelines_tokens.dart';
import 'package:pelines_admin_app/features/locations/models/location.dart';
import 'package:pelines_admin_app/features/locations/providers/locations_providers.dart';
import 'package:pelines_admin_app/features/orders/data/orders_repository.dart';
import 'package:pelines_admin_app/features/orders/models/order_models.dart';
import 'package:pelines_admin_app/features/orders/models/orders_date_filter.dart';
import 'package:pelines_admin_app/features/orders/presentation/today_orders_view.dart';
import 'package:pelines_admin_app/features/orders/presentation/order_preview_card.dart';
import 'package:pelines_admin_app/features/orders/providers/orders_providers.dart';

import 'order_test_data.dart';
import 'upcoming_sheet_helpers.dart';

final location = Location(
  id: 'location-id',
  name: 'Troutdale',
  slug: 'troutdale',
  isActive: true,
  deliveryFeeCents: 0,
  deliveryMinimumCents: 0,
  isAcceptingOrders: true,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

class _Current extends CurrentLocationController {
  @override
  Future<Location?> build() async => location;
}

class _Repository implements OrdersRepository {
  int listCalls = 0, patches = 0, gets = 0;
  Completer<OrderDetail>? pendingPatch;
  final rows = <String, Map<String, dynamic>>{};
  final details = <String, OrderDetail>{};
  _Repository({bool today = false}) {
    for (final status in [
      OrderStatus.pending,
      OrderStatus.confirmed,
      OrderStatus.preparing,
      OrderStatus.ready,
    ]) {
      rows[status.name] = {
        ...orderJson(id: status.name, status: status.name),
        'orderNumber': 'ORD-${status.name}',
        'orderType': status == OrderStatus.confirmed ? 'catering' : 'online',
        'contactName': 'Customer ${status.name}',
        'scheduledFor': DateTime.now()
            .add(Duration(days: today ? 0 : 2))
            .toUtc()
            .toIso8601String(),
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'eventDetails': {'eventName': 'Celebration ${status.name}'},
        'items': [
          {'quantity': 3},
        ],
      };
    }
  }
  @override
  Future<List<OrderSummary>> getOrders({
    required String locationId,
    OrderStatus? status,
  }) async {
    listCalls++;
    return rows.values.map(OrderSummary.fromJson).toList();
  }

  @override
  Future<OrderDetail> getOrderById(String id) async {
    gets++;
    return _detail(id);
  }

  OrderDetail _detail(String id) =>
      details[id] ?? OrderDetail.fromJson({...rows[id]!, 'items': <dynamic>[]});
  @override
  Future<OrderDetail> updateOrderStatus({
    required String orderId,
    required OrderStatus status,
  }) async {
    patches++;
    if (pendingPatch != null) return pendingPatch!.future;
    rows[orderId]!['status'] = status.name;
    return _detail(orderId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _mount(
  WidgetTester tester,
  _Repository repository, {
  double width = 390,
  double height = 1000,
  double scale = 1,
  String language = 'en',
  bool upcoming = true,
  Widget? child,
  DateTime? now,
  String? title,
}) async {
  await tester.binding.setSurfaceSize(Size(width, height));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentLocationProvider.overrideWith(_Current.new),
        ordersRepositoryProvider.overrideWithValue(repository),
        if (now != null) ordersClockProvider.overrideWithValue(() => now),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        locale: Locale(language),
        supportedLocales: AdminLocalizations.supportedLocales,
        localizationsDelegates: const [
          AdminLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: RepaintBoundary(
          key: const Key('orders-card-capture'),
          child: Scaffold(
            appBar: title == null ? null : AppBar(title: Text(title)),
            body:
                child ??
                TodayOrdersView(
                  location: location,
                  onChangeLocation: () {},
                  showLocationSelector: false,
                  webOrders: upcoming,
                  initialDateFilter: upcoming
                      ? OrdersDateFilter.upcoming
                      : OrdersDateFilter.today,
                ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final captureDirectory =
      Platform.environment['PELINES_CARD_CAPTURE_DIRECTORY'];
  if (captureDirectory != null) {
    setUpAll(() async {
      for (final (family, asset) in [
        ('Work Sans', 'assets/fonts/work_sans/WorkSans-VariableFont_wght.ttf'),
        ('Bree Serif', 'assets/fonts/bree_serif/BreeSerif-Regular.ttf'),
        ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
      ]) {
        await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
      }
    });
  }

  for (final (label, size, scale) in [
    ('tablet-horizontal', const Size(1180, 820), 1.0),
    ('tablet-vertical', const Size(820, 1180), 1.3),
    ('movil-texto-ampliado', const Size(390, 844), 2.0),
  ]) {
    testWidgets('paired order card layout $label', (tester) async {
      const event = 'Community dinner and anniversary celebration';
      const name = 'Alexandra del Valle Montgomery';
      final scheduled = DateTime.utc(2026, 12, 18, 22, 30);
      Rect? reference;
      for (final upcoming in [false, true]) {
        await tester.pumpWidget(const SizedBox.shrink());
        final repo = _Repository()..rows.clear();
        final json = orderJson(id: 'fixture-catering', fulfillment: 'delivery')
          ..addAll({
            'orderNumber': 'DEMO-1048',
            'orderType': 'catering',
            'contactName': name,
            'scheduledFor': scheduled.toIso8601String(),
            'eventDetails': {'eventName': event},
            'totalCents': 7575,
            'items': [
              {
                'id': 'fixture-item',
                'productName': 'Roasted vegetable and grilled chicken platter',
                'quantity': 2,
                'unitPriceCents': 3500,
                'lineTotalCents': 7250,
                'notes': 'Pack the tortillas separately.',
                'modifiers': [
                  {
                    'id': 'fixture-modifier',
                    'groupName': 'Salsa',
                    'optionName': 'Extra roasted tomatillo and lime',
                    'priceDeltaCents': 250,
                  },
                ],
              },
            ],
          });
        repo.rows['fixture-catering'] = json;
        repo.details['fixture-catering'] = OrderDetail.fromJson(json);
        await _mount(
          tester,
          repo,
          width: size.width,
          height: size.height,
          scale: scale,
          upcoming: upcoming,
          title: upcoming ? 'Upcoming' : 'Orders / To Do',
          now: DateTime.utc(2026, 12, upcoming ? 17 : 18, 19),
        );
        final card = find.byType(OrderPreviewCard);
        Finder within(String text) =>
            find.descendant(of: card, matching: find.text(text));
        expect(card, findsOneWidget);
        for (final label in [
          'DEMO-1048',
          '2:30 PM',
          'CATERING',
          'Delivery',
          name,
          event,
          r'$75.75',
        ]) {
          expect(within(label), findsOneWidget);
        }
        final bounds = tester.getRect(card);
        if (reference != null) {
          expect(bounds.width, reference.width);
          expect(bounds.height, reference.height);
        }
        reference = bounds;
        final view = upcoming ? 'upcoming' : 'orders';
        if (captureDirectory != null) {
          await _captureCardView(tester, captureDirectory, '$label-$view');
        }
        final modifier = within(
          r'Salsa: Extra roasted tomatillo and lime (+$2.50)',
        );
        expect(modifier, findsOneWidget);
        await tester.ensureVisible(modifier);
        await tester.pumpAndSettle();
        expect(modifier.hitTestable(), findsOneWidget);
        if (captureDirectory != null && scale == 2.0) {
          await _captureCardView(
            tester,
            captureDirectory,
            '$label-$view-articulos',
          );
        }
        expect(repo.patches, 0);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets(
    'Upcoming Picked Up uses real snapshot, type/search/status filters and Refresh',
    (tester) async {
      final repo = _Repository();
      repo.rows['picked'] = {
        ...repo.rows['ready']!,
        'id': 'picked',
        'status': 'delivered',
        'orderNumber': 'PICKED-REAL',
        'contactName': 'Collected customer',
      };
      repo.rows['delivery'] = {
        ...repo.rows['picked']!,
        'id': 'delivery',
        'fulfillmentType': 'delivery',
      };
      await _mount(tester, repo, width: 800);
      expect(find.text('Picked Up · 1'), findsOneWidget);
      final pickedTab = find.byKey(const Key('todo-tab-delivered'));
      await tester.ensureVisible(pickedTab);
      await tester.tap(pickedTab);
      await tester.pumpAndSettle();
      expect(find.text('PICKED-REAL').hitTestable(), findsOneWidget);
      final calls = repo.listCalls;
      await tester.enterText(find.byType(TextField), 'Collected customer');
      await tester.pumpAndSettle();
      expect(find.text('Picked Up · 1'), findsOneWidget);
      expect(find.text('Ready · 0'), findsOneWidget);
      await upcomingType(tester, 'catering');
      expect(find.text('Picked Up · 0'), findsOneWidget);
      await upcomingType(tester, 'all');
      expect(find.text('Picked Up · 1'), findsOneWidget);
      await upcomingTap(tester, 'upcoming-filters');
      await upcomingTap(tester, 'upcoming-status-delivered');
      await upcomingTap(tester, 'upcoming-sheet-apply');
      expect(find.text('Picked Up · 1'), findsOneWidget);
      repo.rows.remove('picked');
      await tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pumpAndSettle();
      expect(find.text('Picked Up · 0'), findsOneWidget);
      expect(repo.listCalls, calls + 1);
      expect(repo.patches, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Search type date status compose; refresh and unchanged Apply preserve controls',
    (tester) async {
      final repo = _Repository();
      await _mount(tester, repo, width: 1400);
      expect(find.byType(DropdownButton<OrderType>), findsNothing);
      expect(find.byKey(const Key('orders-date-selector')), findsNothing);
      expect(find.byType(RadioListTile<OrderStatus?>), findsNothing);
      await tester.enterText(find.byType(TextField), ' celebration confirmed ');
      await tester.pumpAndSettle();
      await upcomingType(tester, 'catering');
      final calls = repo.listCalls;
      await upcomingTap(tester, 'upcoming-filters');
      await upcomingDate(
        tester,
        'from',
        DateTime.now().add(const Duration(days: 1)),
      );
      await upcomingDate(
        tester,
        'to',
        DateTime.now().add(const Duration(days: 4)),
      );
      await upcomingTap(tester, 'upcoming-status-confirmed');
      await upcomingTap(tester, 'upcoming-sheet-apply');
      expect(find.text('Confirmed · 1'), findsOneWidget);
      expect(find.text('Waiting · 0'), findsOneWidget);
      for (final state in ['pending', 'confirmed', 'preparing', 'ready']) {
        expect(find.byKey(Key('todo-column-$state')), findsOneWidget);
      }
      await upcomingTap(tester, 'upcoming-filters');
      await upcomingTap(tester, 'upcoming-sheet-apply');
      expect(repo.listCalls, calls);
      await tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pumpAndSettle();
      expect(repo.listCalls, calls + 1);
      expect(find.text('Confirmed · 1'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        ' celebration confirmed ',
      );
      await upcomingTap(tester, 'upcoming-sort');
      expect(
        tester
            .widget<RadioGroup<OrderType?>>(find.byType(RadioGroup<OrderType?>))
            .groupValue,
        OrderType.catering,
      );
      await upcomingDismiss(tester);
      await upcomingTap(tester, 'upcoming-filters');
      expect(
        tester
            .widget<RadioGroup<OrderStatus?>>(
              find.byType(RadioGroup<OrderStatus?>),
            )
            .groupValue,
        OrderStatus.confirmed,
      );
      await upcomingTap(tester, 'upcoming-status-delivered');
      await upcomingTap(tester, 'upcoming-sheet-apply');
      expect(find.byType(OrderPreviewCard), findsNothing);
      for (final label in ['Waiting', 'Confirmed', 'Preparing', 'Ready']) {
        expect(find.text('$label · 0'), findsOneWidget);
      }
      await upcomingTap(tester, 'upcoming-filters');
      await upcomingTap(tester, 'upcoming-filter-reset');
      await upcomingTap(tester, 'upcoming-sheet-apply');
      expect(find.text('Confirmed · 1'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        ' celebration confirmed ',
      );
      expect(repo.listCalls, calls + 1);
    },
  );

  testWidgets(
    'Upcoming scope, filtered counts, sorting, reset and real channel compose',
    (tester) async {
      final repo = _Repository();
      repo.rows['pending']!['source'] = 'ios';
      repo.rows['today'] = {
        ...repo.rows['pending']!,
        'id': 'today',
        'orderNumber': 'TODAY',
        'scheduledFor': DateTime.now().toUtc().toIso8601String(),
      };
      repo.rows['past'] = {
        ...repo.rows['pending']!,
        'id': 'past',
        'orderNumber': 'PAST',
        'scheduledFor': DateTime.now()
            .subtract(const Duration(days: 2))
            .toUtc()
            .toIso8601String(),
      };
      repo.rows['unpaid'] = {
        ...repo.rows['pending']!,
        'id': 'unpaid',
        'paymentStatus': 'unpaid',
      };
      repo.rows['foreign'] = {
        ...repo.rows['pending']!,
        'id': 'foreign',
        'locationId': 'another',
      };
      repo.rows['later'] = {
        ...repo.rows['pending']!,
        'id': 'later',
        'orderNumber': 'LATER',
        'scheduledFor': DateTime.now()
            .add(const Duration(days: 5))
            .toUtc()
            .toIso8601String(),
      };
      await _mount(tester, repo, width: 1400);
      expect(find.text('TODAY'), findsNothing);
      expect(find.text('PAST'), findsNothing);
      expect(find.text('Waiting · 2'), findsOneWidget);
      expect(find.text('iOS'), findsWidgets);
      expect(find.text('Web'), findsNothing);
      final pendingColumn = find.byKey(const Key('todo-column-pending'));
      expect(
        tester
            .widgetList<OrderPreviewCard>(
              find.descendant(
                of: pendingColumn,
                matching: find.byType(OrderPreviewCard),
              ),
            )
            .map((c) => c.order.id),
        ['pending', 'later'],
      );
      final calls = repo.listCalls;
      for (final query in [
        '  customer confirmed  ',
        'CELEBRATION CONFIRMED',
        'ORD-CONFIRMED',
      ]) {
        await tester.enterText(find.byType(TextField), query);
        await tester.pumpAndSettle();
        expect(find.byType(OrderPreviewCard), findsOneWidget);
        expect(find.text('Confirmed · 1'), findsOneWidget);
        expect(find.text('Waiting · 0'), findsOneWidget);
      }
      expect(find.byType(ChoiceChip), findsNothing);
      for (final s in ['pending', 'confirmed', 'preparing', 'ready']) {
        expect(find.byKey(Key('todo-column-$s')), findsOneWidget);
      }
      await upcomingType(tester, 'online');
      expect(find.byType(OrderPreviewCard), findsNothing);
      await upcomingType(tester, 'all');
      expect(find.byType(OrderPreviewCard), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.text('Waiting · 2'), findsOneWidget);
      expect(repo.listCalls, calls);
      expect(repo.patches, 0);
    },
  );
  testWidgets('wide board groups only real states and scrolls to Ready', (
    tester,
  ) async {
    await _mount(tester, _Repository(), width: 1100);
    expect(find.byKey(const Key('todo-column-pending')), findsOneWidget);
    final board = find.byKey(const Key('todo-board-scroll'));
    await tester.ensureVisible(board);
    final readyTab = find.byKey(const Key('todo-tab-ready'));
    await tester.ensureVisible(readyTab);
    await tester.pumpAndSettle();
    await tester.tap(readyTab);
    await tester.pumpAndSettle();
    expect(find.text('ORD-ready').hitTestable(), findsOneWidget);
    expect(find.byType(OrderPreviewCard), findsNWidgets(4));
    expect(find.byKey(const Key('todo-column-ready')), findsOneWidget);
    expect(find.text('ORD-ready'), findsOneWidget);
    expect(find.byKey(const Key('orders-column-picked_up')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (state, payment) in [
    ('pending', 'unpaid'),
    ('confirmed', 'failed'),
    ('delivered', 'paid'),
    ('cancelled', 'paid'),
    ('unknown', 'paid'),
  ]) {
    testWidgets('preview has no unsafe action for $state/$payment', (
      tester,
    ) async {
      final repository = _Repository();
      final order = OrderSummary.fromJson({
        ...repository.rows['pending']!,
        'status': state,
        'paymentStatus': payment,
      });
      await _mount(
        tester,
        repository,
        child: SingleChildScrollView(child: OrderPreviewCard(order: order)),
      );
      expect(find.byKey(const Key('order-primary-action')), findsNothing);
      expect(find.text('View'), findsOneWidget);
      expect(repository.patches, 0);
      expect(repository.gets, 0);
      expect(tester.takeException(), isNull);
    });
  }
  for (final (width, scale, language) in [
    (320.0, 2.0, 'es'),
    (390.0, 1.0, 'en'),
    (768.0, 1.0, 'en'),
    (1024.0, 2.0, 'es'),
    (1400.0, 1.0, 'en'),
  ]) {
    testWidgets('Upcoming adapts cards/board at $width/$scale/$language', (
      tester,
    ) async {
      final repository = _Repository();
      repository.rows['confirmed']!['contactName'] = 'Customer with a long name that must wrap without hiding operational information';
      await _mount(
        tester,
        repository,
        width: width,
        scale: scale,
        language: language,
      );
      expect(find.byKey(const Key('upcoming-filters')), findsOneWidget);
      final sort = find.byKey(const Key('upcoming-sort'));
      final filters = find.byKey(const Key('upcoming-filters'));
      for (final control in [sort, filters]) {
        expect(
          tester.widget<OutlinedButton>(control).style!.shape!.resolve({}),
          isA<StadiumBorder>(),
        );
        expect(tester.getSize(control).height, greaterThanOrEqualTo(48));
      }
      expect(
        tester.getSize(sort).width,
        closeTo(tester.getSize(filters).width, .01),
      );
      if (width - 32 >= 320 * scale) {
        expect(
          tester.getRect(sort).center.dy,
          closeTo(tester.getRect(filters).center.dy, 1),
        );
      } else {
        expect(
          tester.getRect(filters).top,
          greaterThanOrEqualTo(tester.getRect(sort).bottom),
        );
      }
      expect(find.byIcon(Icons.search), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byType(PelinesFilterBar), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const Key('todo-board-scroll')),
        250,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('todo-board-scroll')), findsOneWidget);
      for (final status in ['pending', 'confirmed', 'preparing', 'ready']) {
        final column = find.byKey(Key('todo-column-$status'));
        expect(column, findsOneWidget);
        expect(find.byKey(Key('todo-tab-$status')), findsOneWidget);
        final header = find.descendant(
          of: column,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.header == true,
          ),
        );
        expect(header, findsOneWidget);
        final badge = tester.widget<PelinesStateBadge>(
          find.byKey(Key('todo-column-heading-$status')),
        );
        final tab = tester.widget<OutlinedButton>(
          find.byKey(Key('todo-tab-$status')),
        );
        expect(badge.background, tab.style!.backgroundColor!.resolve({}));
        expect(badge.foreground, tab.style!.foregroundColor!.resolve({}));
        expect(badge.dot, isTrue);
        expect(
          find.descendant(of: header, matching: find.textContaining(' · 1')),
          findsOneWidget,
        );
      }
      final card = find.byType(OrderPreviewCard).first;
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: card,
          matching: find.byWidgetPredicate(
            (w) => w is PelinesStateBadge && w.dot,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.byType(PelinesStateBadge)),
        findsNWidgets(3),
      );
      final action = find.descendant(
        of: card,
        matching: find.byKey(const Key('order-primary-action')),
      );
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'search and type compose locally without requests or losing date/status',
    (tester) async {
      final repository = _Repository();
      await _mount(tester, repository);
      final calls = repository.listCalls;
      await tester.enterText(find.byType(TextField), 'missing customer');
      await tester.pumpAndSettle();
      expect(find.byType(OrderPreviewCard), findsNothing);
      await tester.enterText(find.byType(TextField), 'Celebration confirmed');
      await tester.pumpAndSettle();
      expect(find.byType(OrderPreviewCard), findsOneWidget);
      await upcomingType(tester, 'online');
      expect(find.byType(OrderPreviewCard), findsNothing);
      await upcomingType(tester, 'catering');
      expect(find.byType(OrderPreviewCard), findsOneWidget);
      expect(repository.listCalls, calls);
      expect(repository.patches, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('To Do has four status columns without date or search filters', (
    tester,
  ) async {
    await _mount(
      tester,
      _Repository(today: true),
      width: 1400,
      upcoming: false,
    );
    expect(find.byKey(const Key('orders-date-selector')), findsNothing);
    expect(find.byKey(const Key('orders-search')), findsNothing);
    expect(find.byKey(const Key('orders-board')), findsNothing);
    for (final status in ['pending', 'confirmed', 'preparing', 'ready']) {
      expect(find.byKey(Key('todo-column-$status')), findsOneWidget);
    }
    expect(find.text('ORD-pending'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final entry in [
    (OrderStatus.pending, 'Accept order', PelinesColors.successForeground),
    (OrderStatus.confirmed, 'Start preparing', PelinesColors.successForeground),
    (OrderStatus.preparing, 'Mark ready', PelinesColors.preparing),
    (OrderStatus.ready, 'Mark picked up', PelinesColors.blue),
  ]) {
    testWidgets(
      'preview keeps valid ${entry.$1.name} action with semantic color',
      (tester) async {
        final repository = _Repository();
        final order = OrderSummary.fromJson(repository.rows[entry.$1.name]!);
        await _mount(
          tester,
          repository,
          child: SingleChildScrollView(child: OrderPreviewCard(order: order)),
        );
        final button = find.byKey(const Key('order-primary-action'));
        expect(
          find.descendant(of: button, matching: find.text(entry.$2)),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(button)
              .style!
              .backgroundColor!
              .resolve({}),
          entry.$3,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'styled Accept still waits for canonical mutation and blocks double tap',
    (tester) async {
      final repository = _Repository()..pendingPatch = Completer<OrderDetail>();
      final order = OrderSummary.fromJson(repository.rows['pending']!);
      await _mount(
        tester,
        repository,
        child: SingleChildScrollView(child: OrderPreviewCard(order: order)),
      );
      final button = find.byKey(const Key('order-primary-action'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      expect(repository.patches, 1);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      repository.rows['pending']!['status'] = 'confirmed';
      repository.pendingPatch!.complete(repository._detail('pending'));
      await tester.pumpAndSettle();
      expect(find.text('Start preparing'), findsOneWidget);
      expect(repository.gets, greaterThanOrEqualTo(2));
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _captureCardView(
  WidgetTester tester,
  String directory,
  String file,
) async {
  final surface = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('orders-card-capture')),
  );
  await tester.runAsync(() async {
    final image = await surface.toImage(pixelRatio: 1);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await File('$directory/$file.png').writeAsBytes(png.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
