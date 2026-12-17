
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/class_model.dart';

class ClassRepository {
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  ClassRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  String _generateJoinCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();

    return List.generate(
      6,
      (_) => chars[random.nextInt(chars.length)],
    ).join();
  }

  Future<void> _checkUserRole(String expectedRole) async {
    final currentUser = _auth.currentUser;

    if (currentUser == null) {
      throw Exception('Please login first.');
    }

    final userDoc = await _firestore
        .collection('users')
        .doc(currentUser.uid)
        .get();

    if (!userDoc.exists ||
        userDoc.data()?['role'] != expectedRole) {
      throw Exception('You are not allowed to perform this action.');
    }
  }

  Future<ClassModel> createClass({
    required String name,
  }) async {
    await _checkUserRole('teacher');

    final currentUser = _auth.currentUser!;
    final cleanName = name.trim();

    if (cleanName.isEmpty) {
      throw Exception('Class name cannot be empty.');
    }

    String joinCode;
    bool codeExists;

    do {
      joinCode = _generateJoinCode();

      final existing = await _firestore
          .collection('classes')
          .where('joinCode', isEqualTo: joinCode)
          .limit(1)
          .get();

      codeExists = existing.docs.isNotEmpty;
    } while (codeExists);

    final document = _firestore.collection('classes').doc();

    final classModel = ClassModel(
      id: document.id,
      name: cleanName,
      teacherID: currentUser.uid,
      joinCode: joinCode,
      createdAt: DateTime.now(),
    );

    await document.set(classModel.toMap());

    return classModel;
  }

  Future<ClassModel> joinClass({
    required String joinCode,
  }) async {
    await _checkUserRole('student');

    final currentUser = _auth.currentUser!;
    final cleanCode = joinCode.trim().toUpperCase();

    final result = await _firestore
        .collection('classes')
        .where('joinCode', isEqualTo: cleanCode)
        .limit(1)
        .get();

    if (result.docs.isEmpty) {
      throw Exception('Invalid class code.');
    }

    final classDoc = result.docs.first;
    final classModel = ClassModel.fromMap(
      classDoc.id,
      classDoc.data(),
    );

    final enrollmentID = '${classDoc.id}_${currentUser.uid}';

    final enrollmentRef = _firestore
        .collection('enrollments')
        .doc(enrollmentID);

    final enrollment = await enrollmentRef.get();

    if (enrollment.exists) {
      throw Exception('You already joined this class.');
    }

    await enrollmentRef.set({
      'classID': classDoc.id,
      'studentID': currentUser.uid,
      'className': classModel.name,
      'joinCode': cleanCode,
      'joinedAt': DateTime.now().toIso8601String(),
    });

    return classModel;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> getTeacherClasses() {
    final currentUser = _auth.currentUser;

    if (currentUser == null) {
      throw Exception('Please login first.');
    }

    return _firestore
        .collection('classes')
        .where('teacherID', isEqualTo: currentUser.uid)
        .snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> getStudentEnrollments() {
    final currentUser = _auth.currentUser;

    if (currentUser == null) {
      throw Exception('Please login first.');
    }

    return _firestore
        .collection('enrollments')
        .where('studentID', isEqualTo: currentUser.uid)
        .snapshots();
  }
}
