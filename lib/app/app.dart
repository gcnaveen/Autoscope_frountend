import 'package:flutter/material.dart';
import 'router.dart';

class AutoScopeApp extends StatelessWidget {
  const AutoScopeApp({super.key});

  @override
  Widget build(BuildContext context) {
    final router = buildRouter();

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: 'Auto Scope',
      theme: ThemeData(
        useMaterial3: true,
        // Fidelity keeps buttons and accents close to the brand blue instead
        // of the muted indigo the default scheme derives from it.
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1E5EFF),
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        ).copyWith(
          // Softer fill for tonal buttons and chips (View Details, Manage).
          secondaryContainer: const Color(0xFFE3EAFF),
          onSecondaryContainer: const Color(0xFF0B3BB5),
        ),
        scaffoldBackgroundColor: const Color(0xFFF6F8FC),
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          margin: EdgeInsets.zero,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0B1220),
          foregroundColor: Colors.white,
        ),
        textTheme: const TextTheme(
          headlineLarge: TextStyle(fontSize: 44, fontWeight: FontWeight.w800),
          headlineMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
          titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          bodyLarge: TextStyle(fontSize: 16),
        ),
      ),
      routerConfig: router,
    );
  }
}

// import 'package:flutter/material.dart';
// import 'package:go_router/go_router.dart';

// class AutoScopeApp extends StatelessWidget {
//   final GoRouter router;

//   const AutoScopeApp({super.key, required this.router});

//   @override
//   Widget build(BuildContext context) {
//     return MaterialApp.router(
//       debugShowCheckedModeBanner: false,
//       title: 'Auto Scope',
//       theme: ThemeData(
//         useMaterial3: true,
//         colorSchemeSeed: const Color(0xFF1E5EFF),
//         scaffoldBackgroundColor: const Color(0xFFF6F8FC),
//         cardTheme: CardThemeData(
//           elevation: 0,
//           shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
//           margin: EdgeInsets.zero,
//         ),
//         appBarTheme: const AppBarTheme(
//           backgroundColor: Color(0xFF0B1220),
//           foregroundColor: Colors.white,
//         ),
//         textTheme: const TextTheme(
//           headlineLarge: TextStyle(fontSize: 44, fontWeight: FontWeight.w800),
//           headlineMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
//           titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
//           bodyLarge: TextStyle(fontSize: 16),
//         ),
//       ),
//       routerConfig: router,
//     );
//   }
// }
