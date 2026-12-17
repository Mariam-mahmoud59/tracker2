import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/attendance_session_model.dart';
import '../models/quiz_model.dart';
import '../models/teacher_attendance_model.dart';
import '../repositories/attendance_repository.dart';
import '../services/distance_service.dart';
import '../services/location_service.dart';

class AttendanceViewModel extends ChangeNotifier {
  final AttendanceRepository _repository;
  final LocationService _locationService;
  final DistanceService _distanceService;

  AttendanceViewModel(
    this._repository, {
    required LocationService locationService,
    required DistanceService distanceService,
  }) : _locationService = locationService,
       _distanceService = distanceService;

  bool _isLoading = false;
  String? _errorMessage;
  AttendanceSessionModel? _createdSession;
  StreamSubscription<List<AttendanceSessionModel>>? _studentSessionsSubscription;
  bool _isLoadingStudentSessions = false;
  String? _studentSessionsError;
  List<AttendanceSessionModel> _studentSessions = const [];
  int _studentSessionsGeneration = 0;
  Future<void> _studentSessionCancelBarrier = Future<void>.value();
  bool _disposed = false;
  bool _isPunching = false;
  String? _punchInMessage;
  String? _punchInMessageSessionID;
  final Set<String> _recordedSessionIDs = {};
  final Set<String> _rejectedPunchInSessionIDs = {};
  Timer? _quizTimer;
  StreamSubscription<QuizSubmissionModel?>? _quizSubmissionSubscription;
  int _quizGeneration = 0;
  bool _isLoadingQuiz = false;
  bool _isSubmittingQuiz = false;
  bool _isQuizExpired = false;
  bool _isQuizSubmitted = false;
  bool _isQuizGrading = false;
  String? _quizSessionID;
  Duration _quizRemaining = Duration.zero;
  QuizAttemptData? _quizAttempt;
  final Map<int, int> _quizAnswers = {};
  int? _quizScore;
  String? _quizMessage;
  StreamSubscription<List<AttendanceSessionModel>>? _teacherSessionsSubscription;
  StreamSubscription<TeacherAttendanceSessionDetails>? _teacherDetailsSubscription;
  int _teacherDashboardGeneration = 0;
  int _teacherDetailsGeneration = 0;
  bool _isLoadingTeacherSessions = false;
  String? _teacherSessionsError;
  List<AttendanceSessionModel> _teacherSessions = const [];
  bool _isLoadingTeacherDetails = false;
  String? _teacherDetailsError;
  TeacherAttendanceSessionDetails? _teacherSessionDetails;

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  AttendanceSessionModel? get createdSession => _createdSession;
  bool get isLoadingStudentSessions => _isLoadingStudentSessions;
  String? get studentSessionsError => _studentSessionsError;
  List<AttendanceSessionModel> get studentSessions => _studentSessions;
  bool get isPunching => _isPunching;
  String? get punchInMessage => _punchInMessage;
  String? get punchInMessageSessionID => _punchInMessageSessionID;
  bool isAttendanceRecorded(String sessionID) =>
      _recordedSessionIDs.contains(sessionID);
  bool isPunchInRejected(String sessionID) =>
      _rejectedPunchInSessionIDs.contains(sessionID);
  bool get isLoadingQuiz => _isLoadingQuiz;
  bool get isSubmittingQuiz => _isSubmittingQuiz;
  bool get isQuizExpired => _isQuizExpired;
  bool get isQuizSubmitted => _isQuizSubmitted;
  bool get isQuizGrading => _isQuizGrading;
  String? get quizSessionID => _quizSessionID;
  Duration get quizRemaining => _quizRemaining;
  QuizAttemptData? get quizAttempt => _quizAttempt;
  Map<int, int> get quizAnswers => Map.unmodifiable(_quizAnswers);
  int? get quizScore => _quizScore;
  String? get quizMessage => _quizMessage;
  bool get isLoadingTeacherSessions => _isLoadingTeacherSessions;
  String? get teacherSessionsError => _teacherSessionsError;
  List<AttendanceSessionModel> get teacherSessions => _teacherSessions;
  bool get isLoadingTeacherDetails => _isLoadingTeacherDetails;
  String? get teacherDetailsError => _teacherDetailsError;
  TeacherAttendanceSessionDetails? get teacherSessionDetails =>
      _teacherSessionDetails;

  Future<int?> watchTeacherAttendanceSessions({String? classID}) async {
    final generation = ++_teacherDashboardGeneration;
    final oldSubscription = _teacherSessionsSubscription;
    _teacherSessionsSubscription = null;
    await oldSubscription?.cancel();
    if (_disposed || generation != _teacherDashboardGeneration) return null;

    _isLoadingTeacherSessions = true;
    _teacherSessionsError = null;
    _teacherSessions = const [];
    notifyListeners();
    try {
      final subscription = _repository
          .watchTeacherAttendanceSessions(classID: classID)
          .listen((sessions) {
        if (_disposed || generation != _teacherDashboardGeneration) return;
        _teacherSessions = sessions;
        _isLoadingTeacherSessions = false;
        _teacherSessionsError = null;
        notifyListeners();
      }, onError: (Object error) {
        if (_disposed || generation != _teacherDashboardGeneration) return;
        _teacherSessionsError = _readableError(error);
        _isLoadingTeacherSessions = false;
        notifyListeners();
      });
      if (_disposed || generation != _teacherDashboardGeneration) {
        await subscription.cancel();
        return null;
      }
      _teacherSessionsSubscription = subscription;
      return generation;
    } catch (error) {
      if (_disposed || generation != _teacherDashboardGeneration) return null;
      _teacherSessionsError = _readableError(error);
      _isLoadingTeacherSessions = false;
      notifyListeners();
      return generation;
    }
  }

  Future<void> watchTeacherSessionDetails(
    AttendanceSessionModel session,
  ) async {
    final generation = ++_teacherDetailsGeneration;
    final oldSubscription = _teacherDetailsSubscription;
    _teacherDetailsSubscription = null;
    await oldSubscription?.cancel();
    if (_disposed || generation != _teacherDetailsGeneration) return;

    _isLoadingTeacherDetails = true;
    _teacherDetailsError = null;
    _teacherSessionDetails = null;
    notifyListeners();
    try {
      final subscription = _repository
          .watchTeacherSessionDetails(session)
          .listen((details) {
        if (_disposed || generation != _teacherDetailsGeneration) return;
        _teacherSessionDetails = details;
        _isLoadingTeacherDetails = false;
        _teacherDetailsError = null;
        notifyListeners();
      }, onError: (Object error) {
        if (_disposed || generation != _teacherDetailsGeneration) return;
        _teacherDetailsError = _readableError(error);
        _isLoadingTeacherDetails = false;
        notifyListeners();
      });
      if (_disposed || generation != _teacherDetailsGeneration) {
        await subscription.cancel();
        return;
      }
      _teacherDetailsSubscription = subscription;
    } catch (error) {
      if (_disposed || generation != _teacherDetailsGeneration) return;
      _teacherDetailsError = _readableError(error);
      _isLoadingTeacherDetails = false;
      notifyListeners();
    }
  }

  Future<void> stopTeacherSessionDetails() async {
    final generation = ++_teacherDetailsGeneration;
    final subscription = _teacherDetailsSubscription;
    _teacherDetailsSubscription = null;
    await subscription?.cancel();
    if (_disposed || generation != _teacherDetailsGeneration) return;
    _teacherSessionDetails = null;
    _isLoadingTeacherDetails = false;
    _teacherDetailsError = null;
    if (!_disposed) notifyListeners();
  }

  Future<void> stopTeacherAttendanceSessions(int generation) async {
    if (generation != _teacherDashboardGeneration) return;
    final stopGeneration = ++_teacherDashboardGeneration;
    final detailsGeneration = ++_teacherDetailsGeneration;
    final sessionsSubscription = _teacherSessionsSubscription;
    final detailsSubscription = _teacherDetailsSubscription;
    _teacherSessionsSubscription = null;
    _teacherDetailsSubscription = null;
    await sessionsSubscription?.cancel();
    await detailsSubscription?.cancel();
    if (_disposed ||
        stopGeneration != _teacherDashboardGeneration ||
        detailsGeneration != _teacherDetailsGeneration) {
      return;
    }
    _teacherSessions = const [];
    _teacherSessionDetails = null;
    _isLoadingTeacherSessions = false;
    _isLoadingTeacherDetails = false;
  }

  String _readableError(Object error) =>
      error.toString().replaceFirst('Exception: ', '');

  Future<int?> openQuizAttempt(AttendanceSessionModel session) async {
    final generation = ++_quizGeneration;
    _quizTimer?.cancel();
    _quizTimer = null;
    await _quizSubmissionSubscription?.cancel();
    _quizSubmissionSubscription = null;

    // Preserve in-progress local selections when reopening the same active quiz.
    final canResumeLocal = _quizSessionID == session.id &&
        _quizAttempt != null &&
        !_isQuizSubmitted &&
        !_isQuizExpired &&
        _quizAttempt!.questions.isNotEmpty;
    if (canResumeLocal) {
      _isLoadingQuiz = false;
      _isSubmittingQuiz = false;
      _quizMessage = null;
      _startQuizTimer(_quizAttempt!.expiryTime, generation);
      notifyListeners();
      return generation;
    }

    _isLoadingQuiz = true;
    _isSubmittingQuiz = false;
    _isQuizExpired = false;
    _isQuizSubmitted = false;
    _isQuizGrading = false;
    _quizAttempt = null;
    _quizSessionID = session.id;
    _quizAnswers.clear();
    _quizScore = null;
    _quizMessage = null;
    notifyListeners();

    try {
      final attempt = await _repository.loadQuizAttempt(session.id);
      if (_disposed || generation != _quizGeneration) return null;
      _quizAttempt = attempt;
      for (var i = 0; i < attempt.previousAnswers.length; i++) {
        _quizAnswers[i] = attempt.previousAnswers[i];
      }
      _isQuizSubmitted = attempt.submitted;
      _quizScore = attempt.score;
      _isQuizGrading = attempt.submitted && attempt.score == null;
      _quizMessage = attempt.gradingFailed
          ? 'The quiz was submitted, but grading did not complete.'
          : attempt.score == null && attempt.submitted
              ? 'Quiz submitted. Waiting for the result...'
              : attempt.score == null
                  ? null
                  : 'Quiz submitted. Your score is ${attempt.score}/5.';
      _isLoadingQuiz = false;

      if (attempt.submitted) {
        if (attempt.score == null && !attempt.gradingFailed) {
          _watchQuizResult(session.id, generation);
        }
      } else {
        _startQuizTimer(attempt.expiryTime, generation);
      }
      notifyListeners();
      return generation;
    } on AttendanceFailure catch (failure) {
      if (_disposed || generation != _quizGeneration) return null;
      _isLoadingQuiz = false;
      _quizMessage = _quizFailureMessage(failure.code);
      notifyListeners();
      return generation;
    } catch (_) {
      if (_disposed || generation != _quizGeneration) return null;
      _isLoadingQuiz = false;
      _quizMessage = 'Could not load this quiz. Please try again.';
      notifyListeners();
      return generation;
    }
  }

  void selectQuizAnswer(int questionIndex, int optionIndex) {
    if (_isQuizSubmitted || _isSubmittingQuiz || _isQuizExpired) return;
    if (questionIndex < 0 ||
        questionIndex >= (_quizAttempt?.questions.length ?? 0) ||
        optionIndex < 0 ||
        optionIndex >= 4) {
      return;
    }
    _quizAnswers[questionIndex] = optionIndex;
    notifyListeners();
  }

  Future<bool> submitQuiz() async {
    final attempt = _quizAttempt;
    if (attempt == null ||
        _isQuizSubmitted ||
        _isSubmittingQuiz ||
        _isQuizExpired) {
      return false;
    }
    if (_quizAnswers.length != 5 ||
        List.generate(5, (index) => _quizAnswers.containsKey(index)).contains(false)) {
      _quizMessage = 'Answer all five questions before submitting.';
      notifyListeners();
      return false;
    }

    _isSubmittingQuiz = true;
    _quizMessage = null;
    notifyListeners();
    try {
      final score = await _repository.submitQuizAnswers(
        sessionID: attempt.sessionID,
        answers: List.generate(5, (index) => _quizAnswers[index]!),
      );
      _isQuizSubmitted = true;
      _quizTimer?.cancel();
      _quizScore = score;
      _isQuizGrading = score == null;
      _quizMessage = score == null
          ? 'Quiz submitted. Waiting for the result...'
          : 'Quiz submitted. Your score is $score/5.';
      if (score == null) {
        _watchQuizResult(attempt.sessionID, _quizGeneration);
      }
      return true;
    } on AttendanceFailure catch (failure) {
      _quizMessage = _quizFailureMessage(failure.code);
      if (failure.code == AttendanceFailureCode.quizAlreadySubmitted) {
        _isQuizSubmitted = true;
      }
      return false;
    } catch (error) {
      final msg = error.toString().replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
      _quizMessage = msg.isNotEmpty
          ? msg
          : 'Could not submit the quiz. Please try again.';
      return false;
    } finally {
      _isSubmittingQuiz = false;
      notifyListeners();
    }
  }

  void _startQuizTimer(DateTime expiryTime, int generation) {
    void updateRemaining() {
      if (_disposed || generation != _quizGeneration) return;
      final remaining = expiryTime.difference(DateTime.now().toUtc());
      _quizRemaining = remaining.isNegative ? Duration.zero : remaining;
      if (_quizRemaining == Duration.zero) {
        _isQuizExpired = true;
        _quizTimer?.cancel();
        _quizMessage = 'Time is up. The quiz can no longer be changed or submitted.';
      }
      notifyListeners();
    }

    updateRemaining();
    if (!_isQuizExpired) {
      _quizTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        updateRemaining();
      });
    }
  }

  void _watchQuizResult(String sessionID, int generation) {
    _quizSubmissionSubscription?.cancel();
    _quizSubmissionSubscription = _repository
        .watchQuizSubmission(sessionID)
        .listen((submission) {
      if (_disposed || generation != _quizGeneration || submission == null) {
        return;
      }
      if (submission.gradingFailed) {
        _isQuizGrading = false;
        _quizMessage = 'The quiz was submitted, but grading did not complete.';
      } else if (submission.score != null) {
        _quizScore = submission.score;
        _isQuizGrading = false;
        _quizMessage = 'Quiz submitted. Your score is ${submission.score}/5.';
      }
      notifyListeners();
    }, onError: (_) {
      if (_disposed || generation != _quizGeneration) return;
      _isQuizGrading = false;
      _quizMessage = 'Quiz submitted, but the result could not be loaded.';
      notifyListeners();
    });
  }

  String _quizFailureMessage(AttendanceFailureCode code) {
    switch (code) {
      case AttendanceFailureCode.notSignedIn:
        return 'Please log in again to take this quiz.';
      case AttendanceFailureCode.notStudent:
        return 'Only students can take this quiz.';
      case AttendanceFailureCode.notEnrolled:
        return 'This quiz is not for one of your classes.';
      case AttendanceFailureCode.sessionExpired:
        return 'This quiz session has expired.';
      case AttendanceFailureCode.sessionNotStarted:
        return 'This quiz session has not started yet.';
      case AttendanceFailureCode.quizAlreadySubmitted:
        return 'Your quiz has already been submitted.';
      case AttendanceFailureCode.invalidQuiz:
      case AttendanceFailureCode.invalidSession:
        return 'This quiz session is invalid.';
      case AttendanceFailureCode.alreadyRecorded:
      case AttendanceFailureCode.outsideRadius:
      case AttendanceFailureCode.invalidLocation:
        return 'This action is not available for the quiz.';
    }
  }

  Future<void> closeQuizAttempt(int generation) async {
    if (generation != _quizGeneration) return;
    _quizGeneration++;
    _quizTimer?.cancel();
    _quizTimer = null;
    final subscription = _quizSubmissionSubscription;
    _quizSubmissionSubscription = null;
    await subscription?.cancel();
    _isLoadingQuiz = false;
    _isSubmittingQuiz = false;

    // Keep in-progress answers for the same session so the student can reopen
    // the dialog before submitting. Submitted/expired attempts are kept until a
    // different session is opened.
    if (_isQuizSubmitted || _isQuizExpired || _quizAttempt == null) {
      // Keep submitted/expired state visible only until next open; no-op here.
    }
  }

  Future<void> _cancelStudentSessionsSubscription() {
    final subscription = _studentSessionsSubscription;
    _studentSessionsSubscription = null;
    final cancellation = subscription?.cancel();
    _studentSessionCancelBarrier = _studentSessionCancelBarrier
        .catchError((Object _) {})
        .then((_) async {
          await cancellation;
        });
    return _studentSessionCancelBarrier;
  }

  Future<bool> punchIn(AttendanceSessionModel session) async {
    if (_isPunching || _recordedSessionIDs.contains(session.id)) return false;

    _isPunching = true;
    _punchInMessage = null;
    _punchInMessageSessionID = session.id;
    notifyListeners();

    try {
      late final ({double latitude, double longitude}) location;
      try {
        location = await _locationService.getCurrentLocation();
      } on LocationServiceException {
        rethrow;
      } catch (_) {
        throw const LocationServiceException(
          'Could not get your location. Check location permission and GPS.',
        );
      }
      final distance = _distanceService.distanceInMeters(
        fromLatitude: session.latitude ?? double.nan,
        fromLongitude: session.longitude ?? double.nan,
        toLatitude: location.latitude,
        toLongitude: location.longitude,
      );
      await _repository.recordPunchIn(
        sessionID: session.id,
        latitude: location.latitude,
        longitude: location.longitude,
        distance: distance,
      );
      _recordedSessionIDs.add(session.id);
      _rejectedPunchInSessionIDs.remove(session.id);
      _punchInMessage = 'Attendance recorded successfully.';
      return true;
    } on LocationServiceException catch (error) {
      _punchInMessage = error.message;
      return false;
    } on DistanceCalculationException catch (error) {
      _punchInMessage = error.message;
      return false;
    } on AttendanceFailure catch (failure) {
      switch (failure.code) {
        case AttendanceFailureCode.notSignedIn:
          _punchInMessage = 'Please log in again to record attendance.';
          break;
        case AttendanceFailureCode.notStudent:
          _punchInMessage = 'Only students can punch in.';
          break;
        case AttendanceFailureCode.invalidSession:
          _punchInMessage =
              'This session is invalid or does not belong to one of your classes.';
          break;
        case AttendanceFailureCode.sessionExpired:
          _punchInMessage = 'This attendance session has expired.';
          break;
        case AttendanceFailureCode.sessionNotStarted:
          _punchInMessage = 'This attendance session has not started yet.';
          break;
        case AttendanceFailureCode.notEnrolled:
          _punchInMessage =
              'You are not enrolled in the class for this session.';
          break;
        case AttendanceFailureCode.alreadyRecorded:
          _recordedSessionIDs.add(session.id);
          _punchInMessage = 'Your attendance has already been recorded.';
          break;
        case AttendanceFailureCode.outsideRadius:
          _recordedSessionIDs.add(session.id);
          _rejectedPunchInSessionIDs.add(session.id);
          _punchInMessage = 'You are outside the attendance area.';
          break;
        case AttendanceFailureCode.invalidLocation:
          _punchInMessage = 'Could not get a valid GPS location. Try again.';
          break;
        case AttendanceFailureCode.invalidQuiz:
        case AttendanceFailureCode.quizAlreadySubmitted:
          _punchInMessage = 'This action is not available for Punch In.';
          break;
      }
      return false;
    } catch (error) {
      final msg = error.toString().replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
      _punchInMessage = msg.isNotEmpty
          ? msg
          : 'Could not save attendance. Please try again.';
      return false;
    } finally {
      _isPunching = false;
      notifyListeners();
    }
  }

  Future<int?> watchStudentAttendanceSessionsForClass(String classID) async {
    final generation = ++_studentSessionsGeneration;
    _studentSessions = const [];
    _studentSessionsError = null;
    _punchInMessage = null;
    _punchInMessageSessionID = null;
    _isLoadingStudentSessions = true;
    notifyListeners();

    await _cancelStudentSessionsSubscription();
    if (_disposed || generation != _studentSessionsGeneration) return null;

    try {
      final subscription = _repository
          .watchAttendanceSessions(classIDs: [classID])
          .listen(
        (sessions) {
          if (_disposed || generation != _studentSessionsGeneration) return;
          _studentSessions = sessions;
          _isLoadingStudentSessions = false;
          _studentSessionsError = null;
          notifyListeners();
        },
        onError: (Object error) {
          if (_disposed || generation != _studentSessionsGeneration) return;
          _studentSessionsError =
              error.toString().replaceFirst('Exception: ', '');
          _studentSessions = const [];
          _isLoadingStudentSessions = false;
          notifyListeners();
        },
      );
      if (_disposed || generation != _studentSessionsGeneration) {
        await subscription.cancel();
        return null;
      }
      _studentSessionsSubscription = subscription;
      return generation;
    } catch (error) {
      if (_disposed || generation != _studentSessionsGeneration) return null;
      _studentSessionsError =
          error.toString().replaceFirst('Exception: ', '');
      _isLoadingStudentSessions = false;
      notifyListeners();
      return generation;
    }
  }

  Future<void> stopWatchingStudentSessions(int generation) async {
    if (generation != _studentSessionsGeneration) return;
    _studentSessionsGeneration++;
    _isLoadingStudentSessions = false;
    _studentSessions = const [];
    await _cancelStudentSessionsSubscription();
  }

  Future<bool> createSession({
    required String classID,
    required AttendanceMode mode,
    required double radius,
    List<QuizQuestionDraft>? quizQuestions,
  }) async {
    if (_isLoading) return false;

    _isLoading = true;
    _errorMessage = null;
    _createdSession = null;
    notifyListeners();

    try {
      final location = mode == AttendanceMode.punchIn
          ? await _locationService.getCurrentLocation()
          : null;
      _createdSession = await _repository.createSession(
        classID: classID,
        mode: mode,
        latitude: location?.latitude,
        longitude: location?.longitude,
        radius: radius,
        quizQuestions: quizQuestions,
      );
      return true;
    } catch (error) {
      _errorMessage = error.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _studentSessionsGeneration++;
    unawaited(_cancelStudentSessionsSubscription());
    _quizGeneration++;
    _quizTimer?.cancel();
    final quizSubscription = _quizSubmissionSubscription;
    _quizSubmissionSubscription = null;
    if (quizSubscription != null) unawaited(quizSubscription.cancel());
    super.dispose();
  }
}
