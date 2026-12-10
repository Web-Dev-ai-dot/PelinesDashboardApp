import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'navigation/admin_navigation.dart';

import '../features/printing/presentation/printer_settings_screen.dart';
import '../features/printing/presentation/printing_shell.dart';

import '../features/account/presentation/admin_home_screen.dart';
import '../features/account/presentation/account_screen.dart';
import '../features/analytics/presentation/analytics_screen.dart';
import '../features/auth/models/admin_session.dart';
import '../features/auth/presentation/login_screen.dart';
import '../features/auth/providers/auth_providers.dart';
import '../features/locations/presentation/store_operations_screen.dart';
import '../features/locations/presentation/delivery_settings_screen.dart';
import '../features/orders/presentation/order_detail_screen.dart';
import '../features/orders/presentation/historical_orders_screen.dart';
import '../features/orders/presentation/orders_calendar_screen.dart';
import '../features/orders/presentation/order_alert_shell.dart';
import '../features/menu/models/menu_models.dart';
import '../features/menu/presentation/menu_screens.dart';
import '../features/menu/presentation/product_form_screen.dart';
import '../features/menu/presentation/category_form_screen.dart';
import '../features/menu/presentation/modifier_form_screen.dart';
import '../features/promotions/presentation/promotion_detail_screen.dart';
import '../features/promotions/presentation/promotion_form_screen.dart';
import '../features/promotions/presentation/promotions_screen.dart';

enum AuthRouteStatus { loading, authenticated, unauthenticated }

String? authRedirect({
  required AuthRouteStatus status,
  required String location,
}) {
  final bool atLogin = location == '/login';
  return switch (status) {
    AuthRouteStatus.loading =>
      atLogin || location == '/loading' ? null : '/loading',
    AuthRouteStatus.authenticated =>
      location.startsWith('/app') ? null : '/app',
    AuthRouteStatus.unauthenticated => atLogin ? null : '/login',
  };
}

final routerProvider = Provider<GoRouter>((Ref ref) {
  final _RouterRefresh refresh = _RouterRefresh(ref);
  ref.onDispose(refresh.dispose);

  final navigation = AdminNavigationController();
  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (BuildContext context, GoRouterState routerState) {
      final AsyncValue<AdminSession?> auth = ref.read(authControllerProvider);
      final AuthRouteStatus status = auth.isLoading
          ? AuthRouteStatus.loading
          : auth.asData?.value != null
          ? AuthRouteStatus.authenticated
          : AuthRouteStatus.unauthenticated;
      return authRedirect(
        status: status,
        location: routerState.matchedLocation,
      );
    },
    routes: <RouteBase>[
      GoRoute(
        path: '/',
        builder: (BuildContext context, GoRouterState state) =>
            const AuthLoadingScreen(),
      ),
      GoRoute(
        path: '/loading',
        builder: (BuildContext context, GoRouterState state) =>
            const AuthLoadingScreen(),
      ),
      GoRoute(
        path: '/login',
        builder: (BuildContext context, GoRouterState state) =>
            const LoginScreen(),
      ),
      ShellRoute(
        observers: [navigation],
        builder: (BuildContext context, GoRouterState state, Widget child) =>
            PrintingShell(
              child: OrderAlertShell(
                child: AdminNavigationShell(
                  controller: navigation,
                  path: state.uri.path,
                  upcoming: state.uri.queryParameters['view'] == 'upcoming',
                  child: child,
                ),
              ),
            ),
        routes: <RouteBase>[
          GoRoute(
            path: '/app',
            builder: (BuildContext context, GoRouterState state) =>
                AdminHomeScreen(
                  upcoming: state.uri.queryParameters['view'] == 'upcoming',
                ),
            routes: <RouteBase>[
              GoRoute(
                path: 'analytics',
                builder: (_, _) => const AnalyticsScreen(),
              ),
              GoRoute(
                path: 'printing',
                builder: (_, _) => const PrinterSettingsScreen(),
              ),
              GoRoute(
                path: 'menu',
                builder: (_, _) => const MenuLandingScreen(),
              ),
              GoRoute(
                path: 'store-operations',
                builder: (_, _) => const StoreOperationsScreen(),
              ),
              GoRoute(
                path: 'store/locations',
                builder: (_, _) => const StoreOperationsScreen(
                  section: StoreOperationsSection.locations,
                ),
              ),
              GoRoute(
                path: 'store/pickup-settings',
                builder: (_, _) => const PickupSettingsScreen(),
              ),
              GoRoute(
                path: 'store/delivery-settings',
                builder: (_, _) => const DeliverySettingsScreen(),
              ),
              GoRoute(
                path: 'account',
                builder: (_, _) => const AccountScreen(),
              ),
              GoRoute(
                path: 'promotions',
                builder: (_, _) => const PromotionsScreen(),
              ),
              GoRoute(
                path: 'promotions/new',
                builder: (_, state) => PromotionFormScreen(
                  generateCode: state.uri.queryParameters['generate'] == 'true',
                ),
              ),
              GoRoute(
                path: 'promotions/:id/edit',
                builder: (_, state) => PromotionFormScreen(
                  discountId: state.pathParameters['id']!,
                ),
              ),
              GoRoute(
                path: 'promotions/:id',
                builder: (_, state) => PromotionDetailScreen(
                  discountId: state.pathParameters['id']!,
                ),
              ),
              GoRoute(
                path: 'menu/store/categories',
                builder: (_, _) => const RegularCategoriesScreen(),
              ),
              GoRoute(
                path: 'menu/store/products/new',
                pageBuilder: (_, state) => NewMenuItemPage(
                  key: state.pageKey,
                  categoryId: '',
                  categoryName: '',
                ),
              ),
              GoRoute(
                path: 'menu/catering/categories',
                builder: (_, _) => const CateringCategoriesScreen(),
              ),
              GoRoute(
                path: 'menu/catering/products/new',
                pageBuilder: (_, state) => NewMenuItemPage(
                  key: state.pageKey,
                  kind: MenuKind.catering,
                  categoryId: '',
                  categoryName: '',
                ),
              ),
              GoRoute(
                path: 'menu/:kind',
                builder: (_, state) => MenuCategoriesScreen(
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                ),
              ),
              GoRoute(
                path: 'menu/:kind/categories/new',
                pageBuilder: (_, state) => NewCategoryPage(
                  key: state.pageKey,
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                ),
              ),
              GoRoute(
                path: 'menu/:kind/categories/:categoryId/edit',
                builder: (_, state) => CategoryFormScreen(
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                  categoryId: state.pathParameters['categoryId']!,
                ),
              ),
              GoRoute(
                path: 'menu/:kind/categories/:categoryId',
                builder: (_, state) => MenuProductsScreen(
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                  categoryId: state.pathParameters['categoryId']!,
                  categoryName: state.uri.queryParameters['name'] ?? 'Products',
                ),
              ),
              GoRoute(
                path: 'menu/:kind/categories/:categoryId/products/new',
                pageBuilder: (_, state) {
                  final kind = MenuKind.fromJson(state.pathParameters['kind']);
                  final categoryId = state.pathParameters['categoryId']!;
                  final categoryName =
                      state.uri.queryParameters['category'] ?? 'Category';
                  if (kind == MenuKind.store || kind == MenuKind.catering) {
                    return NewMenuItemPage(
                      key: state.pageKey,
                      kind: kind,
                      categoryId: categoryId,
                      categoryName: categoryName,
                    );
                  }
                  return MaterialPage(
                    key: state.pageKey,
                    child: ProductFormScreen(
                      kind: kind,
                      categoryId: categoryId,
                      categoryName: categoryName,
                    ),
                  );
                },
              ),
              GoRoute(
                path: 'menu/:kind/categories/:categoryId/products/:productId/edit',
                builder: (_, state) => ProductFormScreen(
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                  categoryId: state.pathParameters['categoryId']!,
                  productId: state.pathParameters['productId']!,
                  categoryName:
                      state.uri.queryParameters['category'] ?? 'Category',
                ),
              ),
              GoRoute(
                path: 'menu/:kind/categories/:categoryId/products/:productId/modifiers/new',
                builder: (_, state) => ModifierFormScreen(
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                  categoryId: state.pathParameters['categoryId']!,
                  productId: state.pathParameters['productId']!,
                ),
              ),
              GoRoute(
                path: 'menu/:kind/categories/:categoryId/products/:productId/modifiers/:groupId/edit',
                builder: (_, state) => ModifierFormScreen(
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                  categoryId: state.pathParameters['categoryId']!,
                  productId: state.pathParameters['productId']!,
                  groupId: state.pathParameters['groupId']!,
                ),
              ),
              GoRoute(
                path: 'menu/:kind/categories/:categoryId/products/:productId/modifiers/:groupId/options/new',
                builder: (_, state) => ModifierFormScreen(
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                  categoryId: state.pathParameters['categoryId']!,
                  productId: state.pathParameters['productId']!,
                  groupId: state.pathParameters['groupId']!,
                  optionForm: true,
                ),
              ),
              GoRoute(
                path: 'menu/:kind/categories/:categoryId/products/:productId/modifiers/:groupId/options/:optionId/edit',
                builder: (_, state) => ModifierFormScreen(
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                  categoryId: state.pathParameters['categoryId']!,
                  productId: state.pathParameters['productId']!,
                  groupId: state.pathParameters['groupId']!,
                  optionId: state.pathParameters['optionId']!,
                  optionForm: true,
                ),
              ),
              GoRoute(
                path: 'menu/:kind/categories/:categoryId/products/:productId',
                builder: (_, state) => MenuProductDetailScreen(
                  kind: MenuKind.fromJson(state.pathParameters['kind']),
                  categoryId: state.pathParameters['categoryId']!,
                  productId: state.pathParameters['productId']!,
                  categoryName:
                      state.uri.queryParameters['category'] ?? 'Category',
                ),
              ),
              GoRoute(
                path: 'orders/calendar',
                builder: (BuildContext context, GoRouterState state) =>
                    const OrdersCalendarScreen(),
              ),
              GoRoute(
                path: 'orders/completed',
                builder: (BuildContext context, GoRouterState state) =>
                    const HistoricalOrdersScreen(
                      kind: HistoricalOrdersKind.completed,
                    ),
              ),
              GoRoute(
                path: 'orders/cancelled',
                builder: (BuildContext context, GoRouterState state) =>
                    const HistoricalOrdersScreen(
                      kind: HistoricalOrdersKind.cancelled,
                    ),
              ),
              GoRoute(
                path: 'orders/:id',
                builder: (BuildContext context, GoRouterState state) =>
                    OrderDetailScreen(orderId: state.pathParameters['id']!),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

class _RouterRefresh extends ChangeNotifier {
  _RouterRefresh(Ref ref) {
    _subscription = ref.listen<AsyncValue<AdminSession?>>(
      authControllerProvider,
      (_, _) => notifyListeners(),
    );
  }

  late final ProviderSubscription<AsyncValue<AdminSession?>> _subscription;

  @override
  void dispose() {
    _subscription.close();
    super.dispose();
  }
}

class AuthLoadingScreen extends StatelessWidget {
  const AuthLoadingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
