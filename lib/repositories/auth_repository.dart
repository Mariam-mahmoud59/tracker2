
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/user_model.dart';

class AuthRepository {
  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;

  AuthRepository({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
  })  : _auth = auth ?? FirebaseAuth.instance,
        _firestore = firestore ?? FirebaseFirestore.instance;

  // Create a new account
  Future<UserModel> register({
    required String name,
    required String email,
    required String password,
    required String role,
  }) async {
    final credential = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );

    final firebaseUser = credential.user!;

    final user = UserModel(
      uid: firebaseUser.uid,
      name: name.trim(),
      email: email.trim(),
      role: role,
      createdAt: DateTime.now(),
    );

    try {
      await _firestore
          .collection('users')
          .doc(firebaseUser.uid)
          .set(user.toMap());
    } catch (_) {
      await _auth.signOut();
      rethrow;
    }

    return user;
  }

  // Login
  Future<UserModel> login({
    required String email,
    required String password,
  }) async {
    final credential = await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );

    final uid = credential.user!.uid;

    final document =
        await _firestore.collection('users').doc(uid).get();

    if (!document.exists || document.data() == null) {
      await _auth.signOut();
      throw Exception('User profile was not found. Please contact support.');
    }

    return UserModel.fromMap(document.data()!);
  }

  // Logout
  Future<void> logout() async {
    await _auth.signOut();
  }

  // Authentication state
  Stream<User?> get authStateChanges {
    return _auth.authStateChanges();
  }
}
