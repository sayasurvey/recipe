import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/auth/presentation/login_screen.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_recipes_screen.dart';
import 'package:recipe_pocket/features/folders/presentation/folders_screen.dart';
import 'package:recipe_pocket/features/home/presentation/home_screen.dart';
import 'package:recipe_pocket/features/home/presentation/main_shell_screen.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/book_recipe_import_screen.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_detail_screen.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_form_screen.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/url_recipe_import_screen.dart';
import 'package:recipe_pocket/features/settings/presentation/settings_screen.dart';

/// アプリ内で使用するルートパス定数。
class AppRoutes {
  AppRoutes._();

  static const String splash = '/splash';
  static const String login = '/login';
  static const String home = '/';
  static const String folders = '/folders';
  static const String folderRecipes = '/folders/:id';
  static const String settings = '/settings';
  static const String recipeCreate = '/recipes/new';
  static const String recipeBookImport = '/recipes/import/book';
  static const String recipeUrlImport = '/recipes/import/url';
  static const String recipeDetail = '/recipes/:id';
  static const String recipeEdit = '/recipes/:id/edit';

  static String folderRecipesPath(String id) =>
      '/folders/${Uri.encodeComponent(id)}';
  static String recipeDetailPath(String id) =>
      '/recipes/${Uri.encodeComponent(id)}';
  static String recipeEditPath(String id) =>
      '/recipes/${Uri.encodeComponent(id)}/edit';
}

/// 認証状態ストリームの変化を `go_router` に通知するための ChangeNotifier。
///
/// `isLoading` と `isSignedIn` の組み合わせのみを select することで、
/// トークン更新等による不要な `redirect` 再評価を防止する。
class _AuthRouterRefreshNotifier extends ChangeNotifier {
  _AuthRouterRefreshNotifier(Ref ref) {
    ref.listen(
      authStateChangesProvider.select(
        (asyncUser) => (
          isLoading: asyncUser.isLoading,
          isSignedIn: asyncUser.value != null,
        ),
      ),
      (_, _) => notifyListeners(),
    );
  }
}

/// 認証状態の初回読み込み中に表示するスプラッシュ画面。
class _AuthLoadingScreen extends StatelessWidget {
  const _AuthLoadingScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: CircularProgressIndicator(),
      ),
    );
  }
}

/// 既存レシピを読み込んで編集画面に渡すラッパー。
///
/// 初回読み込み成功後はその `Recipe` をスナップショットとして保持し、
/// 編集中に別端末等でレシピが削除されて `null` が流れてきても
/// 入力途中のフォームが予告なく破棄されないようにする。
class _RecipeEditRouteScreen extends ConsumerStatefulWidget {
  const _RecipeEditRouteScreen({required this.recipeId});

  final String recipeId;

  @override
  ConsumerState<_RecipeEditRouteScreen> createState() =>
      _RecipeEditRouteScreenState();
}

class _RecipeEditRouteScreenState
    extends ConsumerState<_RecipeEditRouteScreen> {
  Recipe? _initialRecipe;

  @override
  void didUpdateWidget(covariant _RecipeEditRouteScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recipeId != widget.recipeId) {
      _initialRecipe = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initialRecipe != null) {
      return RecipeFormScreen(initialRecipe: _initialRecipe);
    }

    final recipeAsync = ref.watch(recipeByIdProvider(widget.recipeId));

    return recipeAsync.when(
      loading: () => Scaffold(
        appBar: AppBar(title: const Text('レシピを編集')),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => Scaffold(
        appBar: AppBar(title: const Text('レシピを編集')),
        body: const Center(
          child: Text('レシピの読み込みに失敗しました。'),
        ),
      ),
      data: (recipe) {
        if (recipe == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('レシピを編集')),
            body: const Center(
              child: Text('レシピが見つかりませんでした。'),
            ),
          );
        }
        _initialRecipe = recipe;
        return RecipeFormScreen(initialRecipe: recipe);
      },
    );
  }
}

/// アプリ全体のルート定義と認証リダイレクト制御を提供する Provider。
final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = _AuthRouterRefreshNotifier(ref);
  ref.onDispose(refreshNotifier.dispose);

  return GoRouter(
    initialLocation: AppRoutes.splash,
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      final authState = ref.read(authStateChangesProvider);
      final location = state.matchedLocation;

      if (authState.isLoading) {
        return location == AppRoutes.splash ? null : AppRoutes.splash;
      }

      final isSignedIn = authState.value != null;
      final isLoginRoute = location == AppRoutes.login;
      final isSplashRoute = location == AppRoutes.splash;

      if (!isSignedIn) {
        return isLoginRoute ? null : AppRoutes.login;
      }
      if (isLoginRoute || isSplashRoute) {
        return AppRoutes.home;
      }
      return null;
    },
    routes: [
      GoRoute(
        path: AppRoutes.splash,
        name: 'splash',
        builder: (context, state) => const _AuthLoadingScreen(),
      ),
      GoRoute(
        path: AppRoutes.login,
        name: 'login',
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.recipeCreate,
        name: 'recipeCreate',
        builder: (context, state) {
          final extra = state.extra;
          final prefill = extra is Recipe ? extra : null;
          return RecipeFormScreen(
            prefillRecipe: prefill,
            initialSourceType: prefill?.sourceType ?? RecipeSourceType.manual,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.recipeBookImport,
        name: 'recipeBookImport',
        builder: (context, state) => const BookRecipeImportScreen(),
      ),
      GoRoute(
        path: AppRoutes.recipeUrlImport,
        name: 'recipeUrlImport',
        builder: (context, state) => const UrlRecipeImportScreen(),
      ),
      GoRoute(
        path: AppRoutes.folderRecipes,
        name: 'folderRecipes',
        builder: (context, state) => FolderRecipesScreen(
          folderId: state.pathParameters['id'] ?? '',
        ),
      ),
      GoRoute(
        path: AppRoutes.recipeDetail,
        name: 'recipeDetail',
        builder: (context, state) => RecipeDetailScreen(
          recipeId: state.pathParameters['id'] ?? '',
        ),
      ),
      GoRoute(
        path: AppRoutes.recipeEdit,
        name: 'recipeEdit',
        builder: (context, state) => _RecipeEditRouteScreen(
          recipeId: state.pathParameters['id'] ?? '',
        ),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainShellScreen(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.home,
                name: 'home',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.folders,
                name: 'folders',
                builder: (context, state) => const FoldersScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.settings,
                name: 'settings',
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
