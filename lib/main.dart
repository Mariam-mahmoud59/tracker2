import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:provider/provider.dart';

import 'firebase_options.dart';
import 'repositories/auth_repository.dart';
import 'viewmodels/auth_viewmodel.dart';
import 'views/auth/auth_view.dart';
import 'repositories/class_repository.dart';
import 'viewmodels/class_viewmodel.dart';
import 'repositories/attendance_repository.dart';
import 'repositories/quiz_ai_repository.dart';
import 'services/distance_service.dart';
import 'services/location_service.dart';
import 'services/quiz_ai_service.dart';
import 'viewmodels/attendance_viewmodel.dart';
import 'viewmodels/quiz_ai_viewmodel.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthViewModel(AuthRepository())..initializeAuthListener()),
        ChangeNotifierProvider(
          create: (_) => ClassViewModel(ClassRepository()),
        ),
        ChangeNotifierProvider(
          create: (_) => AttendanceViewModel(
            AttendanceRepository(),
            locationService: LocationService(),
            distanceService: DistanceService(),
          ),
        ),
        ChangeNotifierProvider(
          create: (_) =>
              QuizAiViewModel(QuizAiRepository(service: QuizAiService())),
        ),
      ],
      child: const ClassTrackApp(),
    ),
  );
}

class ClassTrackApp extends StatelessWidget {
  const ClassTrackApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ClassTrack',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF5F6FA),
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();

    if (!auth.isAuthReady) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (auth.currentUser != null) {
      return const DashboardScreen();
    }

    return const LoginScreen();
  }
}
