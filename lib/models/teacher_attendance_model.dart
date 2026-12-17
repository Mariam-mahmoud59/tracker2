import 'attendance_record_model.dart';
import 'attendance_session_model.dart';

enum TeacherStudentAttendanceStatus { present, rejected, absent, pending }

class TeacherStudentAttendance {
  final String studentID;
  final TeacherStudentAttendanceStatus status;
  final AttendanceRecordModel? record;
  final bool quizSubmitted;
  final bool quizGradingFailed;
  final DateTime? submittedAt;
  final int? quizScoreOverride;

  const TeacherStudentAttendance({
    required this.studentID,
    required this.status,
    this.record,
    this.quizSubmitted = false,
    this.quizGradingFailed = false,
    this.submittedAt,
    this.quizScoreOverride,
  });

  int? get quizScore => quizScoreOverride ?? record?.quizScore;
}

class TeacherAttendanceSessionDetails {
  final AttendanceSessionModel session;
  final List<TeacherStudentAttendance> students;

  const TeacherAttendanceSessionDetails({
    required this.session,
    required this.students,
  });

  int get totalStudents => students.length;

  int get presentCount => students
      .where((student) =>
          student.status == TeacherStudentAttendanceStatus.present)
      .length;

  int get rejectedCount => students
      .where((student) =>
          student.status == TeacherStudentAttendanceStatus.rejected)
      .length;

  int get absentCount => students
      .where((student) =>
          student.status == TeacherStudentAttendanceStatus.absent)
      .length;

  int get pendingCount => students
      .where((student) =>
          student.status == TeacherStudentAttendanceStatus.pending)
      .length;

  double? get averageQuizScore {
    final scores = students
        .map((student) => student.quizScore)
        .whereType<int>()
        .toList();
    if (scores.isEmpty) return null;
    return scores.reduce((a, b) => a + b) / scores.length;
  }
}
