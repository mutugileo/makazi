import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/data/data_mode.dart';
import '../../data/vacation_notice_repository.dart';
import 'vacation_notice_notifier.dart';
import 'vacation_notice_ui_state.dart';

final vacationNoticeRepositoryProvider = Provider<VacationNoticeRepository>(
  (ref) => ref.watch(liveDataProvider)
      ? SupabaseVacationNoticeRepository()
      : DemoVacationNoticeRepository(),
);

final vacationNoticeProvider =
    NotifierProvider<VacationNoticeNotifier, VacationNoticeUiState>(
      VacationNoticeNotifier.new,
    );
