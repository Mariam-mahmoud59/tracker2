import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tracker2/main.dart';
import 'package:tracker2/models/user_model.dart';
import 'package:tracker2/repositories/auth_repository.dart';
import 'package:tracker2/viewmodels/auth_viewmodel.dart';
import 'package:tracker2/views/auth/auth_view.dart';

class FakeAuthRepository implements AuthRepository {
  @override
  Future<UserModel> login({required String email, required String password}) {
    throw UnimplementedError();
  }

  @override
  Future<UserModel> register({
    required String name,
    required String email,
    required String password,
    required String role,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> logout() {
    throw UnimplementedError();
  }

  @override
  Stream<User?> get authStateChanges => const Stream.empty();
}

void main() {
  testWidgets('shows the ClassTrack login screen', (tester) async {
    final authViewModel = AuthViewModel(FakeAuthRepository());

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthViewModel>.value(
        value: authViewModel,
        child: const ClassTrackApp(),
      ),
    );

    expect(find.text('Welcome to ClassTrack'), findsOneWidget);
    expect(find.text('Sign in to continue'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Login'), findsOneWidget);
  });

  testWidgets('shows registration fields and allows choosing Teacher', (
    tester,
  ) async {
    final authViewModel = AuthViewModel(FakeAuthRepository());

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthViewModel>.value(
        value: authViewModel,
        child: const MaterialApp(home: RegisterScreen()),
      ),
    );

    expect(find.byType(TextFormField), findsNWidgets(3));
    expect(find.text('Full Name'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Account Type'), findsOneWidget);
    expect(find.text('Student'), findsOneWidget);
    expect(find.text('Create Account'), findsNWidgets(2));

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Teacher').last);
    await tester.pumpAndSettle();

    expect(find.text('Teacher'), findsOneWidget);
    expect(
      find.widgetWithText(ElevatedButton, 'Create Account'),
      findsOneWidget,
    );
  });
}
