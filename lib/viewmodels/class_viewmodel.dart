
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/class_model.dart';
import '../repositories/class_repository.dart';

class ClassViewModel extends ChangeNotifier {
  final ClassRepository _repository;

  ClassViewModel(this._repository);

  bool _isLoading = false;
  String? _errorMessage;
  String? _successMessage;
  ClassModel? _lastCreatedClass;
  ClassModel? _lastJoinedClass;

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String? get successMessage => _successMessage;

  ClassModel? get lastCreatedClass => _lastCreatedClass;
  ClassModel? get lastJoinedClass => _lastJoinedClass;

  Stream<QuerySnapshot<Map<String, dynamic>>> get teacherClasses {
    return _repository.getTeacherClasses();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> get studentEnrollments {
    return _repository.getStudentEnrollments();
  }

  void _startLoading() {
    _isLoading = true;
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
  }

  void _finishLoading() {
    _isLoading = false;
    notifyListeners();
  }

  Future<bool> createClass(String name) async {
    _startLoading();

    try {
      _lastCreatedClass = await _repository.createClass(name: name);
      _successMessage = 'Class created successfully!';
      return true;
    } catch (error) {
      _errorMessage = error.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      _finishLoading();
    }
  }

  Future<bool> joinClass(String code) async {
    _startLoading();

    try {
      _lastJoinedClass = await _repository.joinClass(
        joinCode: code,
      );
      _successMessage = 'You joined the class successfully!';
      return true;
    } catch (error) {
      _errorMessage = error.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      _finishLoading();
    }
  }
}
