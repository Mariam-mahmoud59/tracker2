import 'package:flutter/foundation.dart';

import '../models/attendance_session_model.dart';
import '../repositories/attendance_repository.dart';

class AttendanceViewModel extends ChangeNotifier {
  final AttendanceRepository _repository;

  AttendanceViewModel(this._repository);

  bool _isLoading = false;
  String? _errorMessage;
  AttendanceSessionModel? _createdSession;

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  AttendanceSessionModel? get createdSession => _createdSession;

  Future<bool> createSession({
    required String classID,
    required AttendanceMode mode,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _createdSession = await _repository.createSession(
        classID: classID,
        mode: mode,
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
}
