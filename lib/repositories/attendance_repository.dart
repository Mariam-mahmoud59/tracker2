import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/attendance_record_model.dart';
import '../models/attendance_session_model.dart';
import '../models/quiz_model.dart';
import '../models/teacher_attendance_model.dart';
import '../services/worker_api_service.dart';

enum AttendanceFailureCode {
  notSignedIn,
  notStudent,
  invalidSession,
  sessionExpired,
  sessionNotStarted,
  notEnrolled,
  alreadyRecorded,
  outsideRadius,
  invalidLocation,
  invalidQuiz,
  quizAlreadySubmitted,
}

class AttendanceFailure implements Exception {
  const AttendanceFailure(this.code);

  final AttendanceFailureCode code;
}

class AttendanceRepository {
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final WorkerApiService _workerApi;

  AttendanceRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    WorkerApiService? workerApi,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _workerApi = workerApi ?? WorkerApiService();

  /// Watches unexpired attendance sessions for classes the signed-in student joined.
  /// Class IDs are chunked conservatively to stay within Firestore whereIn limits.
  Stream<List<AttendanceSessionModel>> watchAttendanceSessions({
    required List<String> classIDs,
  }) {
    return _watchPunchInSessions(classIDs);
  }

  Stream<List<AttendanceSessionModel>> watchPunchInSessions({
    required List<String> classIDs,
  }) =>
      watchAttendanceSessions(classIDs: classIDs);

  Stream<List<AttendanceSessionModel>> _watchPunchInSessions(
    List<String> requestedClassIDs,
  ) async* {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Please login first.');
    }

    final requested = requestedClassIDs.where((id) => id.trim().isNotEmpty).toSet();
    if (requested.isEmpty) {
      yield const [];
      return;
    }

    final controller = StreamController<List<AttendanceSessionModel>>();
    final latestByChunk = <String, Map<String, AttendanceSessionModel>>{};
    final readyChunks = <String>{};
    final failedChunks = <String>{};
    final querySubscriptions =
        <String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>{};
    final queryTokens = <String, Object>{};
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? enrollmentSubscription;
    Timer? expiryTimer;
    Set<String> activeChunkKeys = {};
    var membershipReady = false;
    var reportedAllChunksFailed = false;

    void emitCurrent() {
      if (!membershipReady || controller.isClosed) return;
      if (activeChunkKeys.isNotEmpty &&
          !activeChunkKeys.every(
            (key) => readyChunks.contains(key) || failedChunks.contains(key),
          )) {
        return;
      }
      if (activeChunkKeys.isNotEmpty &&
          activeChunkKeys.every(failedChunks.contains)) {
        if (!reportedAllChunksFailed) {
          reportedAllChunksFailed = true;
          controller.addError(
            StateError('Could not load attendance sessions for your classes.'),
          );
          expiryTimer?.cancel();
          unawaited(enrollmentSubscription?.cancel());
          for (final subscription in querySubscriptions.values.toList()) {
            unawaited(subscription.cancel());
          }
          querySubscriptions.clear();
          queryTokens.clear();
        }
        return;
      }

      final now = DateTime.now().toUtc();
      final sessions = activeChunkKeys
          .expand((key) => latestByChunk[key]?.values ?? const <AttendanceSessionModel>[])
        .where((session) =>
              session.status == 'active' &&
              session.expiryTime.isAfter(now))
          .toList()
        ..sort((a, b) => a.expiryTime.compareTo(b.expiryTime));
      controller.add(sessions);
    }

    Future<void> cancelChunk(String key) async {
      final subscription = querySubscriptions.remove(key);
      queryTokens.remove(key);
      latestByChunk.remove(key);
      readyChunks.remove(key);
      failedChunks.remove(key);
      if (subscription != null) await subscription.cancel();
    }

    void rebuildClassStreams(Set<String> enrolledClassIDs) {
      membershipReady = true;
      final allowedIDs = requested.intersection(enrolledClassIDs).toList()..sort();
      // Leave room under Firestore's per-query Rules access-call limit because
      // each candidate class also checks the student's enrollment document.
      const chunkSize = 5;
      final chunks = <List<String>>[];
      for (var i = 0; i < allowedIDs.length; i += chunkSize) {
        chunks.add(allowedIDs.skip(i).take(chunkSize).toList());
      }
      final desiredChunks = <String, List<String>>{
        for (final chunk in chunks) chunk.join('\u0000'): chunk,
      };
      final desiredKeys = desiredChunks.keys.toSet();

      for (final oldKey in activeChunkKeys.difference(desiredKeys).toList()) {
        unawaited(cancelChunk(oldKey));
      }
      activeChunkKeys = desiredKeys;
      reportedAllChunksFailed = false;

      for (final entry in desiredChunks.entries) {
        if (querySubscriptions.containsKey(entry.key)) continue;
        final key = entry.key;
        readyChunks.remove(key);
        failedChunks.remove(key);
        latestByChunk.remove(key);
        final token = Object();
        queryTokens[key] = token;
        final query = _firestore
            .collection(AttendanceSessionModel.collectionName)
            .where('classID', whereIn: entry.value)
            .where('mode', whereIn: ['punch_in', 'quiz'])
            .where('status', isEqualTo: 'active');
        final subscription = query.snapshots().listen(
          (snapshot) {
            if (controller.isClosed ||
                !activeChunkKeys.contains(key) ||
                !identical(queryTokens[key], token)) {
              return;
            }
            readyChunks.add(key);
            failedChunks.remove(key);
            reportedAllChunksFailed = false;
            latestByChunk[key] = {
              for (final doc in snapshot.docs)
                doc.id: AttendanceSessionModel.fromMap(doc.id, doc.data()),
            };
            emitCurrent();
          },
          onError: (Object error, StackTrace stackTrace) {
            if (controller.isClosed ||
                !activeChunkKeys.contains(key) ||
                !identical(queryTokens[key], token)) {
              return;
            }
            failedChunks.add(key);
            latestByChunk.remove(key);
            final failedSubscription = querySubscriptions.remove(key);
            queryTokens.remove(key);
            if (failedSubscription != null) unawaited(failedSubscription.cancel());
            emitCurrent();
          },
        );
        querySubscriptions[key] = subscription;
      }
      emitCurrent();
    }

    controller.onListen = () {
      enrollmentSubscription = _firestore
          .collection('enrollments')
          .where('studentID', isEqualTo: user.uid)
          .snapshots()
          .listen(
        (snapshot) {
          final enrolledClassIDs = snapshot.docs
              .map((doc) => doc.data()['classID'])
              .whereType<String>()
              .toSet();
          rebuildClassStreams(enrolledClassIDs);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (controller.isClosed) return;
          membershipReady = false;
          latestByChunk.clear();
          readyChunks.clear();
          failedChunks.clear();
          for (final key in activeChunkKeys.toList()) {
            unawaited(cancelChunk(key));
          }
          activeChunkKeys = {};
          controller.addError(error, stackTrace);
        },
      );
    };
    expiryTimer = Timer.periodic(const Duration(seconds: 1), (_) => emitCurrent());
    controller.onCancel = () async {
      expiryTimer?.cancel();
      await enrollmentSubscription?.cancel();
      for (final subscription in querySubscriptions.values.toList()) {
        await subscription.cancel();
      }
      querySubscriptions.clear();
    };

    yield* controller.stream;
  }

  Future<AttendanceSessionModel> createSession({
    required String classID,
    required AttendanceMode mode,
    double? latitude,
    double? longitude,
    required double radius,
    List<QuizQuestionDraft>? quizQuestions,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Please login first.');
    }
    if (classID.trim().isEmpty) {
      throw ArgumentError.value(classID, 'classID', 'Cannot be empty.');
    }
    if (radius <= 0) {
      throw ArgumentError.value(radius, 'radius', 'Must be greater than zero.');
    }
    if (mode == AttendanceMode.punchIn &&
        (!_isValidCoordinate(latitude, -90, 90) ||
            !_isValidCoordinate(longitude, -180, 180))) {
      throw ArgumentError('GPS coordinates are required for Punch In sessions.');
    }
    if (mode == AttendanceMode.quiz &&
        (quizQuestions == null ||
            quizQuestions.length != 5 ||
            quizQuestions.any((question) => !question.isValid))) {
      throw const AttendanceFailure(AttendanceFailureCode.invalidQuiz);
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
      latitude: latitude,
      longitude: longitude,
      radius: radius,
      startTime: now,
      expiryTime: now.add(AttendanceSessionModel.sessionDuration),
      status: 'active',
    );

    if (mode == AttendanceMode.quiz) {
      final questionsReference = _firestore
          .collection('quiz_questions')
          .doc(reference.id);
      final answerKeyReference = _firestore
          .collection('quiz_answer_keys')
          .doc(reference.id);
      final batch = _firestore.batch();
      batch.set(reference, session.toMap());
      batch.set(questionsReference, {
        'sessionID': reference.id,
        'classID': classID,
        'teacherID': user.uid,
        'questions': quizQuestions!
            .map((question) => question.toPublicMap())
            .toList(),
      });
      batch.set(answerKeyReference, {
        'sessionID': reference.id,
        'teacherID': user.uid,
        'correctAnswers': quizQuestions
            .map((question) => question.correctAnswerIndex)
            .toList(),
      });
      await batch.commit();
    } else {
      await reference.set(session.toMap());
    }
    return session;
  }

  Future<QuizAttemptData> loadQuizAttempt(String sessionID) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw const AttendanceFailure(AttendanceFailureCode.notSignedIn);
    }
    final userSnapshot = await _firestore.collection('users').doc(user.uid).get();
    if (userSnapshot.data()?['role'] != 'student') {
      throw const AttendanceFailure(AttendanceFailureCode.notStudent);
    }

    final sessionSnapshot = await _firestore
        .collection(AttendanceSessionModel.collectionName)
        .doc(sessionID)
        .get();
    if (!sessionSnapshot.exists || sessionSnapshot.data() == null) {
      throw const AttendanceFailure(AttendanceFailureCode.invalidSession);
    }
    final session = AttendanceSessionModel.fromMap(
      sessionSnapshot.id,
      sessionSnapshot.data()!,
    );
    if (session.mode != AttendanceMode.quiz) {
      throw const AttendanceFailure(AttendanceFailureCode.invalidQuiz);
    }
    final enrollment = await _firestore
        .collection('enrollments')
        .doc('${session.classID}_${user.uid}')
        .get();
    if (!enrollment.exists || enrollment.data()?['studentID'] != user.uid) {
      throw const AttendanceFailure(AttendanceFailureCode.notEnrolled);
    }

    final submissionReference = _firestore
        .collection('quiz_submissions')
        .doc('${sessionID}_${user.uid}');
    final submissionSnapshot = await submissionReference.get();
    if (submissionSnapshot.exists && submissionSnapshot.data() != null) {
      final submission = QuizSubmissionModel.fromMap(submissionSnapshot.data()!);
      return QuizAttemptData(
        sessionID: sessionID,
        expiryTime: session.expiryTime,
        questions: const [],
        previousAnswers: submission.answers,
        score: submission.score,
        submitted: true,
        gradingFailed: submission.gradingFailed,
      );
    }

    final now = DateTime.now().toUtc();
    if (session.startTime.isAfter(now)) {
      throw const AttendanceFailure(AttendanceFailureCode.sessionNotStarted);
    }
    if (session.status != 'active' || !session.expiryTime.isAfter(now)) {
      throw const AttendanceFailure(AttendanceFailureCode.sessionExpired);
    }

    final questionsSnapshot = await _firestore
        .collection('quiz_questions')
        .doc(sessionID)
        .get();
    final rawQuestions = questionsSnapshot.data()?['questions'];
    if (!questionsSnapshot.exists || rawQuestions is! List || rawQuestions.length != 5) {
      throw const AttendanceFailure(AttendanceFailureCode.invalidQuiz);
    }
    try {
      return QuizAttemptData(
        sessionID: sessionID,
        expiryTime: session.expiryTime,
        questions: rawQuestions
            .map((question) => QuizQuestionModel.fromMap(
                  Map<String, dynamic>.from(question as Map),
                ))
            .toList(),
      );
    } catch (_) {
      throw const AttendanceFailure(AttendanceFailureCode.invalidQuiz);
    }
  }

  Future<int?> submitQuizAnswers({
    required String sessionID,
    required List<int> answers,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw const AttendanceFailure(AttendanceFailureCode.notSignedIn);
    }
    if (answers.length != 5 ||
        answers.any((answer) => answer < 0 || answer > 3)) {
      throw const AttendanceFailure(AttendanceFailureCode.invalidQuiz);
    }

    try {
      final result = await _workerApi.postJson('/api/quiz/submit', {
        'sessionID': sessionID,
        'answers': answers,
      });
      final score = result['score'];
      if (score is num) return score.toInt();
      return null;
    } on WorkerApiException catch (error) {
      throw _mapWorkerFailure(error, isQuiz: true);
    }
  }

  Stream<QuizSubmissionModel?> watchQuizSubmission(String sessionID) {
    final user = _auth.currentUser;
    if (user == null) {
      throw const AttendanceFailure(AttendanceFailureCode.notSignedIn);
    }
    return _firestore
        .collection('quiz_submissions')
        .doc('${sessionID}_${user.uid}')
        .snapshots()
        .map((snapshot) => snapshot.exists && snapshot.data() != null
            ? QuizSubmissionModel.fromMap(snapshot.data()!)
            : null);
  }

  Stream<List<AttendanceSessionModel>> watchTeacherAttendanceSessions({
    String? classID,
  }) async* {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Please login first.');

    final userSnapshot = await _firestore.collection('users').doc(user.uid).get();
    if (userSnapshot.data()?['role'] != 'teacher') {
      throw StateError('Only teachers can view attendance dashboards.');
    }

    Query<Map<String, dynamic>> query = _firestore
        .collection(AttendanceSessionModel.collectionName)
        .where('teacherID', isEqualTo: user.uid);

    await for (final snapshot in query.snapshots()) {
      final sessions = snapshot.docs
          .map((doc) => AttendanceSessionModel.fromMap(doc.id, doc.data()))
          .where((session) => classID == null || session.classID == classID)
          .toList()
        ..sort((a, b) => b.startTime.compareTo(a.startTime));
      yield sessions;
    }
  }

  Stream<TeacherAttendanceSessionDetails> watchTeacherSessionDetails(
    AttendanceSessionModel session,
  ) async* {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Please login first.');
    final userSnapshot = await _firestore.collection('users').doc(user.uid).get();
    if (userSnapshot.data()?['role'] != 'teacher' ||
        session.teacherID != user.uid) {
      throw StateError('You are not allowed to view this session.');
    }

    final sessionSnapshot = await _firestore
        .collection(AttendanceSessionModel.collectionName)
        .doc(session.id)
        .get();
    if (!sessionSnapshot.exists ||
        sessionSnapshot.data()?['teacherID'] != user.uid) {
      throw StateError('This attendance session is unavailable.');
    }

    final controller = StreamController<TeacherAttendanceSessionDetails>();
    final enrollments = <String, Map<String, dynamic>>{};
    final records = <String, AttendanceRecordModel>{};
    final submissions = <String, Map<String, dynamic>>{};
    var enrollmentsReady = false;
    var recordsReady = false;
    var submissionsReady = session.mode != AttendanceMode.quiz;
    Timer? expiryTimer;
    final subscriptions = <StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>[];

    DateTime? readDate(Object? value) {
      if (value is Timestamp) return value.toDate().toUtc();
      if (value is DateTime) return value.toUtc();
      if (value is String) return DateTime.tryParse(value)?.toUtc();
      return null;
    }

    void emitIfReady() {
      if (!enrollmentsReady || !recordsReady || !submissionsReady || controller.isClosed) {
        return;
      }

      final now = DateTime.now().toUtc();
      final isExpired = !session.expiryTime.isAfter(now);
      final studentIDs = enrollments.values
          .where((data) {
            if (data['classID'] != session.classID) return false;
            final joinedAt = readDate(data['joinedAt']);
            return joinedAt == null || !joinedAt.isAfter(session.startTime);
          })
          .map((data) => data['studentID'])
          .whereType<String>()
          .toSet()
          .toList()
        ..sort();
      final studentRows = studentIDs.map((studentID) {
        final record = records[studentID];
        final submission = submissions[studentID];
        final submittedAt = readDate(submission?['submittedAt']);
        final submitted = submission != null && submittedAt != null;
        final score = (submission?['gradedScore'] as num?)?.toInt();
        final gradingFailed = submission?['gradingStatus'] == 'failed';
        final effectiveRecord = record ?? (score == null
            ? null
            : AttendanceRecordModel(
                id: '${session.id}_$studentID',
                sessionID: session.id,
                studentID: studentID,
                status: 'present',
                timestamp: submittedAt,
                quizScore: score,
                classID: session.classID,
              ));

        TeacherStudentAttendanceStatus status;
        if (effectiveRecord?.status == 'rejected') {
          status = TeacherStudentAttendanceStatus.rejected;
        } else if (effectiveRecord?.status == 'present' || submitted) {
          status = TeacherStudentAttendanceStatus.present;
        } else if (effectiveRecord?.status == 'absent' || isExpired) {
          status = TeacherStudentAttendanceStatus.absent;
        } else {
          status = TeacherStudentAttendanceStatus.pending;
        }

        return TeacherStudentAttendance(
          studentID: studentID,
          status: status,
          record: effectiveRecord,
          quizSubmitted: submitted,
          quizGradingFailed: gradingFailed,
          submittedAt: submittedAt ?? effectiveRecord?.timestamp,
          quizScoreOverride: score,
        );
      }).toList();

      controller.add(TeacherAttendanceSessionDetails(
        session: session,
        students: studentRows,
      ));
    }

    controller.onListen = () {
      expiryTimer = Timer.periodic(const Duration(seconds: 1), (_) => emitIfReady());
      subscriptions.add(_firestore
          .collection('enrollments')
          .where('classID', isEqualTo: session.classID)
          .snapshots()
          .listen((snapshot) {
        enrollments
          ..clear()
          ..addEntries(snapshot.docs.map((doc) => MapEntry(doc.id, doc.data())));
        enrollmentsReady = true;
        emitIfReady();
      }, onError: (Object error, StackTrace stackTrace) {
        controller.addError(error, stackTrace);
      }));

      subscriptions.add(_firestore
          .collection(AttendanceRecordModel.collectionName)
          .where('sessionID', isEqualTo: session.id)
          .snapshots()
          .listen((snapshot) {
        records
          ..clear()
          ..addEntries(snapshot.docs.map((doc) => MapEntry(
                doc.data()['studentID'] as String? ?? '',
                AttendanceRecordModel.fromMap(doc.id, doc.data()),
              )));
        recordsReady = true;
        emitIfReady();
      }, onError: (Object error, StackTrace stackTrace) {
        controller.addError(error, stackTrace);
      }));

      if (session.mode == AttendanceMode.quiz) {
        subscriptions.add(_firestore
            .collection('quiz_submissions')
            .where('sessionID', isEqualTo: session.id)
            .snapshots()
            .listen((snapshot) {
          submissions
            ..clear()
            ..addEntries(snapshot.docs.map((doc) => MapEntry(
                  doc.data()['studentID'] as String? ?? '',
                  doc.data(),
                )));
          submissionsReady = true;
          emitIfReady();
        }, onError: (Object error, StackTrace stackTrace) {
          controller.addError(error, stackTrace);
        }));
      }
    };
    controller.onCancel = () async {
      expiryTimer?.cancel();
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
    };

    yield* controller.stream;
  }

  Future<AttendanceRecordModel> recordPunchIn({
    required String sessionID,
    required double latitude,
    required double longitude,
    required double distance, // kept for API compatibility; server computes real distance
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw const AttendanceFailure(AttendanceFailureCode.notSignedIn);
    }
    if (!_isValidCoordinate(latitude, -90, 90) ||
        !_isValidCoordinate(longitude, -180, 180)) {
      throw const AttendanceFailure(AttendanceFailureCode.invalidLocation);
    }

    try {
      final result = await _workerApi.postJson('/api/attendance/punch-in', {
        'sessionID': sessionID,
        'latitude': latitude,
        'longitude': longitude,
      });
      final status = result['status'] as String? ?? 'rejected';
      final serverDistance = (result['distanceMeters'] as num?)?.toDouble() ?? distance;
      final record = AttendanceRecordModel(
        id: '${sessionID}_${user.uid}',
        sessionID: sessionID,
        studentID: user.uid,
        timestamp: DateTime.now().toUtc(),
        latitude: latitude,
        longitude: longitude,
        distance: serverDistance,
        status: status,
        classID: null,
      );
      if (status == 'rejected') {
        throw const AttendanceFailure(AttendanceFailureCode.outsideRadius);
      }
      return record;
    } on WorkerApiException catch (error) {
      throw _mapWorkerFailure(error, isQuiz: false);
    }
  }

  AttendanceFailure _mapWorkerFailure(WorkerApiException error, {required bool isQuiz}) {
    switch (error.code) {
      case 'unauthenticated':
        return const AttendanceFailure(AttendanceFailureCode.notSignedIn);
      case 'permission-denied':
        // Could be not enrolled or wrong role.
        if (error.message.toLowerCase().contains('enrolled')) {
          return const AttendanceFailure(AttendanceFailureCode.notEnrolled);
        }
        return AttendanceFailure(isQuiz ? AttendanceFailureCode.notStudent : AttendanceFailureCode.notStudent);
      case 'not-found':
      case 'failed-precondition':
        final msg = error.message.toLowerCase();
        if (msg.contains('expired')) {
          return const AttendanceFailure(AttendanceFailureCode.sessionExpired);
        }
        if (msg.contains('not started')) {
          return const AttendanceFailure(AttendanceFailureCode.sessionNotStarted);
        }
        if (msg.contains('already')) {
          return const AttendanceFailure(
            AttendanceFailureCode.quizAlreadySubmitted,
          );
        }
        if (msg.contains('not active') || msg.contains('closed')) {
          return const AttendanceFailure(AttendanceFailureCode.sessionExpired);
        }
        return AttendanceFailure(
          isQuiz
              ? AttendanceFailureCode.invalidQuiz
              : AttendanceFailureCode.invalidSession,
        );
      case 'invalid-argument':
        return AttendanceFailure(
          isQuiz ? AttendanceFailureCode.invalidQuiz : AttendanceFailureCode.invalidLocation,
        );
      case 'not-configured':
      case 'unavailable':
      case 'deadline-exceeded':
      case 'internal':
        // Preserve the server/network message for transient/config/server issues.
        throw StateError(error.message);
      default:
        return AttendanceFailure(
          isQuiz ? AttendanceFailureCode.invalidQuiz : AttendanceFailureCode.invalidSession,
        );
    }
  }

  bool _isValidCoordinate(double? value, double min, double max) =>
      value != null && value.isFinite && value >= min && value <= max;
}
