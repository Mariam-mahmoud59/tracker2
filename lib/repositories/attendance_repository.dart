import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/attendance_session_model.dart';

class AttendanceRepository {
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  AttendanceRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  Future<AttendanceSessionModel> createSession({
    required String classID,
    required AttendanceMode mode,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Please login first.');
    }
    if (classID.trim().isEmpty) {
      throw ArgumentError.value(classID, 'classID', 'Cannot be empty.');
    }

    final userSnapshot = await _firestore.collection('users').doc(user.uid).get();
    if (userSnapshot.data()?['role'] != 'teacher') {
      throw StateError('Only teachers can start attendance sessions.');
    }

    final classSnapshot = await _firestore.collection('classes').doc(classID).get();
    if (!classSnapshot.exists || classSnapshot.data()?['teacherID'] != user.uid) {
      throw StateError('You can only start a session for your own class.');
    }

    final now = DateTime.now().toUtc();
    final reference =
        _firestore.collection(AttendanceSessionModel.collectionName).doc();
    final session = AttendanceSessionModel(
      id: reference.id,
      classID: classID,
      teacherID: user.uid,
      mode: mode,
      startTime: now,
      expiryTime: now.add(AttendanceSessionModel.sessionDuration),
      status: 'active',
    );

    await reference.set(session.toMap());
    return session;
  }
}
