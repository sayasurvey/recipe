import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/core/theme/app_theme.dart';
import 'package:recipe_pocket/firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  try {
    await FirebaseAppCheck.instance.activate(
      providerAndroid: kDebugMode
          ? const AndroidDebugProvider()
          : const AndroidPlayIntegrityProvider(),
      providerApple: kDebugMode
          ? const AppleDebugProvider()
          : const AppleAppAttestWithDeviceCheckFallbackProvider(),
    );
  } catch (e, st) {
    // 端末やエミュレータ環境で App Check 初期化に失敗してもアプリ起動自体は継続する
    // TODO(monitoring): 本番での検知漏れを防ぐため Crashlytics 等導入時にエラーを記録する
    if (kDebugMode) {
      debugPrint('FirebaseAppCheck activate failed: $e\n$st');
    }
  }
  runApp(const ProviderScope(child: RecipePocketApp()));
}

/// Recipe Pocket のルートウィジェット。
class RecipePocketApp extends ConsumerWidget {
  const RecipePocketApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'Recipe Pocket',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      locale: const Locale('ja', 'JP'),
      supportedLocales: const [Locale('ja', 'JP')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      scrollBehavior: const NoStretchScrollBehavior(),
      routerConfig: router,
    );
  }
}
