import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/attendance_session_model.dart';
import '../../models/teacher_attendance_model.dart';
import '../../viewmodels/attendance_viewmodel.dart';

class TeacherAttendanceDashboard extends StatefulWidget {
  final String classID;
  final String className;

  const TeacherAttendanceDashboard({
    super.key,
    required this.classID,
    required this.className,
  });

  @override
  State<TeacherAttendanceDashboard> createState() =>
      _TeacherAttendanceDashboardState();
}

class _TeacherAttendanceDashboardState
    extends State<TeacherAttendanceDashboard> {
  late final AttendanceViewModel _viewModel;
  int? _watchGeneration;
  AttendanceSessionModel? _selectedSession;

  @override
  void initState() {
    super.initState();
    _viewModel = context.read<AttendanceViewModel>();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startWatching());
  }

  Future<void> _startWatching() async {
    final generation = await _viewModel.watchTeacherAttendanceSessions(
      classID: widget.classID,
    );
    if (!mounted) {
      if (generation != null) {
        await _viewModel.stopTeacherAttendanceSessions(generation);
      }
      return;
    }
    _watchGeneration = generation;
  }

  Future<void> _openDetails(AttendanceSessionModel session) async {
    setState(() => _selectedSession = session);
    await _viewModel.watchTeacherSessionDetails(session);
  }

  Future<void> _closeDetails() async {
    await _viewModel.stopTeacherSessionDetails();
    if (mounted) setState(() => _selectedSession = null);
  }

  @override
  void dispose() {
    final generation = _watchGeneration;
    if (generation != null) {
      _viewModel.stopTeacherAttendanceSessions(generation);
    }
    super.dispose();
  }

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    final date =
        '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
    final time = TimeOfDay.fromDateTime(local).format(context);
    return '$date, $time';
  }

  String _modeLabel(AttendanceMode mode) =>
      mode == AttendanceMode.quiz ? 'Quiz (Mode 2)' : 'GPS Punch In (Mode 1)';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _selectedSession == null
              ? '${widget.className} Attendance'
              : 'Session Details',
        ),
        leading: _selectedSession == null
            ? null
            : IconButton(
                onPressed: _closeDetails,
                icon: const Icon(Icons.arrow_back),
              ),
      ),
      body: Consumer<AttendanceViewModel>(
        builder: (context, viewModel, _) {
          final stateKey = _selectedSession != null ? 'details' : 'sessions';
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              final position = Tween<Offset>(
                begin: const Offset(0.03, 0),
                end: Offset.zero,
              ).animate(animation);
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(position: position, child: child),
              );
            },
            child: KeyedSubtree(
              key: ValueKey(stateKey),
              child: _buildBody(viewModel),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBody(AttendanceViewModel viewModel) {
    if (_selectedSession != null) {
      return _buildDetails(viewModel);
    }
    if (viewModel.isLoadingTeacherSessions) {
      return const Center(child: CircularProgressIndicator());
    }
    if (viewModel.teacherSessionsError != null) {
      return _MessageState(
        icon: Icons.error_outline,
        message: 'Could not load attendance sessions.',
        details: viewModel.teacherSessionsError,
      );
    }
    if (viewModel.teacherSessions.isEmpty) {
      return const _MessageState(
        icon: Icons.event_busy_outlined,
        message: 'No attendance sessions for this class yet.',
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: viewModel.teacherSessions.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final session = viewModel.teacherSessions[index];
        final expired = !session.expiryTime.isAfter(DateTime.now());
        return Card(
          child: ListTile(
            leading: CircleAvatar(
              child: Icon(
                session.mode == AttendanceMode.quiz
                    ? Icons.quiz_outlined
                    : Icons.location_on_outlined,
              ),
            ),
            title: Text(_modeLabel(session.mode)),
            subtitle: Text(
              'Started ${_formatDateTime(session.startTime)}\n'
              '${expired ? 'Expired' : 'Active'} · '
              'Ends ${_formatDateTime(session.expiryTime)}',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openDetails(session),
          ),
        );
      },
    );
  }

  Widget _buildDetails(AttendanceViewModel viewModel) {
    if (viewModel.isLoadingTeacherDetails) {
      return const Center(child: CircularProgressIndicator());
    }
    if (viewModel.teacherDetailsError != null) {
      return _MessageState(
        icon: Icons.error_outline,
        message: 'Could not load session details.',
        details: viewModel.teacherDetailsError,
      );
    }
    final details = viewModel.teacherSessionDetails;
    if (details == null) {
      return const _MessageState(
        icon: Icons.hourglass_empty,
        message: 'Waiting for session details…',
      );
    }

    final quiz = details.session.mode == AttendanceMode.quiz;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          '${widget.className} · ${_modeLabel(details.session.mode)}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Text('Started ${_formatDateTime(details.session.startTime)}'),
        Text('Expires ${_formatDateTime(details.session.expiryTime)}'),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _SummaryCard(label: 'Students', value: '${details.totalStudents}'),
            _SummaryCard(label: 'Present', value: '${details.presentCount}'),
            _SummaryCard(label: 'Absent', value: '${details.absentCount}'),
            _SummaryCard(label: 'Rejected', value: '${details.rejectedCount}'),
            if (details.pendingCount > 0)
              _SummaryCard(label: 'Pending', value: '${details.pendingCount}'),
            if (quiz)
              _SummaryCard(
                label: 'Quiz average',
                value: details.averageQuizScore == null
                    ? '—'
                    : '${details.averageQuizScore!.toStringAsFixed(1)}/5',
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (details.students.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text('No students are enrolled in this class.'),
            ),
          )
        else
          ...details.students.map(
            (student) => _StudentAttendanceTile(
              student: student,
              quiz: quiz,
              formatDateTime: _formatDateTime,
            ),
          ),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final String label;
  final String value;

  const _SummaryCard({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 145,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  switchInCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, animation) {
                    final position = Tween<Offset>(
                      begin: const Offset(0, 0.2),
                      end: Offset.zero,
                    ).animate(animation);
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(position: position, child: child),
                    );
                  },
                  child: Text(
                    value,
                    key: ValueKey(value),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudentAttendanceTile extends StatelessWidget {
  final TeacherStudentAttendance student;
  final bool quiz;
  final String Function(DateTime) formatDateTime;

  const _StudentAttendanceTile({
    required this.student,
    required this.quiz,
    required this.formatDateTime,
  });

  @override
  Widget build(BuildContext context) {
    final status = switch (student.status) {
      TeacherStudentAttendanceStatus.present => 'Present',
      TeacherStudentAttendanceStatus.rejected => 'Rejected',
      TeacherStudentAttendanceStatus.absent => 'Absent',
      TeacherStudentAttendanceStatus.pending => 'Not submitted yet',
    };
    final statusColor = switch (student.status) {
      TeacherStudentAttendanceStatus.present => Colors.green.shade700,
      TeacherStudentAttendanceStatus.rejected => Colors.deepOrange.shade700,
      TeacherStudentAttendanceStatus.absent => Theme.of(
        context,
      ).colorScheme.error,
      TeacherStudentAttendanceStatus.pending => Colors.blueGrey,
    };
    final subtitle = <String>[];
    if (quiz) {
      subtitle.add(
        student.quizSubmitted ? 'Quiz submitted' : 'Quiz not submitted',
      );
      if (student.quizScore != null) {
        subtitle.add('Score ${student.quizScore}/5');
      } else if (student.quizSubmitted && student.quizGradingFailed) {
        subtitle.add('Grading failed');
      } else if (student.quizSubmitted) {
        subtitle.add('Grading in progress');
      }
    }
    if (student.submittedAt != null) {
      subtitle.add('Submitted ${formatDateTime(student.submittedAt!)}');
    } else if (student.record?.timestamp != null) {
      subtitle.add('Recorded ${formatDateTime(student.record!.timestamp!)}');
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        color: statusColor.withValues(alpha: 0.06),
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: statusColor.withValues(alpha: 0.12),
            child: Icon(Icons.person_outline, color: statusColor),
          ),
          title: Text(
            student.studentID,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: subtitle.isEmpty ? null : Text(subtitle.join(' · ')),
          trailing: Text(
            status,
            style: TextStyle(color: statusColor, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  final IconData icon;
  final String message;
  final String? details;

  const _MessageState({
    required this.icon,
    required this.message,
    this.details,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            if (details != null) ...[
              const SizedBox(height: 8),
              Text(details!, textAlign: TextAlign.center),
            ],
          ],
        ),
      ),
    );
  }
}
