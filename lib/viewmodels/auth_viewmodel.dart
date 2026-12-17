
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/user_model.dart';
import '../repositories/auth_repository.dart';

class AuthViewModel extends ChangeNotifier {
  final AuthRepository _authRepository;

  AuthViewModel(this._authRepository);

  bool _isLoading = false;
  bool _isAuthReady = false;
  String? _errorMessage;
  UserModel? _currentUser;
  StreamSubscription<User?>? _authSubscription;

  bool get isLoading => _isLoading;
  bool get isAuthReady => _isAuthReady;
  String? get errorMessage => _errorMessage;
  UserModel? get currentUser => _currentUser;

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  void _clearError() {
    _errorMessage = null;
  }

  void initializeAuthListener() {
    _authSubscription?.cancel();
    _authSubscription = _authRepository.authStateChanges.listen((user) async {
      if (user == null) {
        _currentUser = null;
        _isAuthReady = true;
        notifyListeners();
        return;
      }

      try {
        final document = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();
        if (!document.exists || document.data() == null) {
          throw Exception('User profile was not found.');
        }
        _currentUser = UserModel.fromMap(document.data()!);
        _errorMessage = null;
      } catch (error) {
        _currentUser = null;
        _errorMessage = _getErrorMessage(error);
        // Avoid a stuck half-authenticated state (Firebase signed in but no profile loaded).
        try {
          await _authRepository.logout();
        } catch (_) {}
      } finally {
        _isAuthReady = true;
        notifyListeners();
      }
    }, onError: (Object error) {
      _currentUser = null;
      _errorMessage = _getErrorMessage(error);
      _isAuthReady = true;
      notifyListeners();
    });
  }

  String _getErrorMessage(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'email-already-in-use':
          return 'This email is already registered.';
        case 'invalid-email':
          return 'Please enter a valid email.';
        case 'weak-password':
          return 'Password is too weak.';
        case 'user-not-found':
        case 'wrong-password':
        case 'invalid-credential':
          return 'Invalid email or password.';
        case 'network-request-failed':
          return 'Please check your internet connection.';
        default:
          return error.message ?? 'Authentication failed.';
      }
    }

    return 'Something went wrong. Please try again.';
  }

  Future<bool> register({
    required String name,
    required String email,
    required String password,
    required String role,
  }) async {
    _setLoading(true);
    _clearError();

    try {
      _currentUser = await _authRepository.register(
        name: name,
        email: email,
        password: password,
        role: role,
      );

      return true;
    } catch (error) {
      _errorMessage = _getErrorMessage(error);
      return false;
    } finally {
      _setLoading(false);
    }
  }

  Future<bool> login({
    required String email,
    required String password,
  }) async {
    _setLoading(true);
    _clearError();

    try {
      _currentUser = await _authRepository.login(
        email: email,
        password: password,
      );

      return true;
    } catch (error) {
      _errorMessage = _getErrorMessage(error);
      return false;
    } finally {
      _setLoading(false);
    }
  }

  Future<void> logout() async {
    _setLoading(true);
    _clearError();

    try {
      await _authRepository.logout();
      _currentUser = null;
    } catch (error) {
      _errorMessage = _getErrorMessage(error);
    } finally {
      _setLoading(false);
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }
}
