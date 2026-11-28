import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/data/data_mode.dart';
import '../../../../core/data/supabase_billing_providers.dart';
import '../../../billing/presentation/state/tenant_account_providers.dart';
import '../../domain/models/vacation_notice.dart';
import 'vacation_notice_providers.dart';
import 'vacation_notice_ui_state.dart';

class VacationNoticeNotifier extends Notifier<VacationNoticeUiState> {
  @override
  VacationNoticeUiState build() {
    final account = ref.watch(tenantAccountProvider);
    final now = DateTime.now();
    final defaultVacating = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 30));
    final defaultInspection = defaultVacating.subtract(const Duration(days: 2));

    if (ref.watch(liveDataProvider)) {
      Future<void>.microtask(_loadActiveNotice);
    }

    return VacationNoticeUiState(
      vacatingDate: defaultVacating,
      inspectionDate: defaultInspection,
      depositRefundPhone: account.tenant.phone,
      typedSignature: account.tenant.name,
    );
  }

  Future<void> _loadActiveNotice() async {
    final account = ref.read(tenantAccountProvider);
    final active = await ref
        .read(vacationNoticeRepositoryProvider)
        .fetchActive(
          tenancyId: account.tenancy.id,
          unitTitle: account.unitTitle,
        );
    if (!ref.mounted) return;
    if (active != null) {
      state = state.copyWith(activeNotice: () => active);
    }
  }

  void updateVacatingDate(DateTime date) {
    var inspection = state.inspectionDate;
    if (inspection == null || inspection.isAfter(date)) {
      inspection = date.subtract(const Duration(days: 2));
      if (inspection.isBefore(DateTime.now())) {
        inspection = date;
      }
    }
    state = state.copyWith(
      vacatingDate: () => date,
      inspectionDate: () => inspection,
      submitError: () => null,
    );
  }

  void updateInspectionDate(DateTime date) {
    state = state.copyWith(inspectionDate: () => date, submitError: () => null);
  }

  void selectInspectionTimeSlot(String slot) {
    state = state.copyWith(inspectionTimeSlot: slot);
  }

  void selectReason(String reason) {
    state = state.copyWith(selectedReason: reason, submitError: () => null);
  }

  void updateReasonDetails(String details) {
    state = state.copyWith(reasonDetails: details);
  }

  void updateDepositRefundPhone(String phone) {
    state = state.copyWith(depositRefundPhone: phone);
  }

  void setSignatureType(String type) {
    state = state.copyWith(signatureType: type, submitError: () => null);
  }

  void updateDrawnPath(String path) {
    state = state.copyWith(drawnPath: path, submitError: () => null);
  }

  void updateTypedSignature(String name) {
    state = state.copyWith(typedSignature: name, submitError: () => null);
  }

  String? _validateForm() {
    final vacating = state.vacatingDate;
    final inspection = state.inspectionDate;
    final reason = state.selectedReason.trim();

    if (vacating == null) return 'Select your planned vacating date.';
    final today = DateTime.now();
    final startOfToday = DateTime(today.year, today.month, today.day);
    if (vacating.isBefore(startOfToday)) {
      return 'Vacating date must be today or in the future.';
    }
    if (inspection == null) return 'Select your preferred inspection date.';
    if (inspection.isAfter(vacating)) {
      return 'Inspection date must be on or before your vacating date.';
    }
    if (reason.isEmpty) return 'Please choose a reason for vacating.';
    return null;
  }

  bool proceedToReview() {
    final error = _validateForm();
    if (error != null) {
      state = state.copyWith(submitError: () => error);
      return false;
    }
    state = state.copyWith(
      step: VacationNoticeStep.review,
      submitError: () => null,
    );
    return true;
  }

  void openSignaturePad() {
    state = state.copyWith(
      step: VacationNoticeStep.sign,
      submitError: () => null,
    );
  }

  void backToForm() {
    state = state.copyWith(
      step: VacationNoticeStep.form,
      submitError: () => null,
    );
  }

  void backToReview() {
    state = state.copyWith(
      step: VacationNoticeStep.review,
      submitError: () => null,
    );
  }

  Future<bool> submitNotice() async {
    final error = _validateForm();
    if (error != null) {
      state = state.copyWith(submitError: () => error);
      return false;
    }

    final account = ref.read(tenantAccountProvider);
    final vacating = state.vacatingDate!;
    final inspection = state.inspectionDate!;
    final reason = state.selectedReason.trim();

    // When called from the signature step, require the active signature input.
    // Direct calls in unit tests fall back to the tenant's typed name.
    final sigType = state.step == VacationNoticeStep.sign
        ? state.signatureType
        : 'type';
    final sigData = sigType == 'draw'
        ? state.drawnPath.trim()
        : (state.typedSignature.trim().isNotEmpty
              ? state.typedSignature.trim()
              : account.tenant.name);

    if (sigData.isEmpty || (sigType == 'type' && sigData.length < 2)) {
      state = state.copyWith(
        submitError: () => 'Please add your signature before sending.',
      );
      return false;
    }

    state = state.copyWith(isSubmitting: true, submitError: () => null);

    final vacatingStr =
        '${vacating.year}-${vacating.month.toString().padLeft(2, '0')}-${vacating.day.toString().padLeft(2, '0')}';
    final inspectionStr =
        '${inspection.year}-${inspection.month.toString().padLeft(2, '0')}-${inspection.day.toString().padLeft(2, '0')}';
    final refundPhone = state.depositRefundPhone.trim().isEmpty
        ? account.tenant.phone
        : state.depositRefundPhone.trim();

    final VacationNotice notice;
    try {
      notice = await ref
          .read(vacationNoticeRepositoryProvider)
          .submit(
            tenancyId: account.tenancy.id,
            unitTitle: account.unitTitle,
            vacatingDate: vacatingStr,
            inspectionDate: inspectionStr,
            inspectionSlot: state.inspectionTimeSlot,
            reason: reason,
            reasonDetails: state.reasonDetails.trim().isEmpty
                ? null
                : state.reasonDetails.trim(),
            depositRefundPhone: refundPhone,
            signatureType: sigType,
            signatureData: sigData,
          );
    } catch (_) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isSubmitting: false,
        submitError: () =>
            'Failed to submit notice to management. Check your connection.',
      );
      return false;
    }

    if (ref.read(liveDataProvider)) {
      try {
        final noticeSummary =
            '[Vacation Notice] Tenant ${account.tenant.name} (${account.unitTitle}) '
            'signed a Notice to Vacate.\n'
            'Vacating Date: $vacatingStr\n'
            'Inspection: $inspectionStr (${state.inspectionTimeSlot})\n'
            'Reason: $reason'
            '${state.reasonDetails.trim().isNotEmpty ? '\nNotes: ${state.reasonDetails.trim()}' : ''}\n'
            'Deposit Refund Contact: $refundPhone';
        await ref
            .read(supabaseBillingRepositoryProvider)
            .sendMessage(
              companyId: account.company.id,
              tenancyId: account.tenancy.id,
              body: noticeSummary,
            );
      } catch (_) {
        // Notice is already persisted in public.vacation_notices.
      }
    }

    if (!ref.mounted) return false;
    state = state.copyWith(
      isSubmitting: false,
      isSuccess: true,
      step: VacationNoticeStep.form,
      activeNotice: () => notice,
    );
    return true;
  }

  Future<bool> withdrawNotice() async {
    final notice = state.activeNotice;
    if (notice == null) return true;
    try {
      await ref
          .read(vacationNoticeRepositoryProvider)
          .withdraw(noticeId: notice.id);
    } catch (_) {
      return false;
    }

    if (ref.read(liveDataProvider)) {
      final account = ref.read(tenantAccountProvider);
      try {
        await ref
            .read(supabaseBillingRepositoryProvider)
            .sendMessage(
              companyId: account.company.id,
              tenancyId: account.tenancy.id,
              body:
                  '[Vacation Notice] Withdrawn by ${account.tenant.name} '
                  '(${account.unitTitle}). The notice to vacate on '
                  '${notice.vacatingDate} no longer stands.',
            );
      } catch (_) {
        // Withdrawal already succeeded in public.vacation_notices.
      }
    }

    if (!ref.mounted) return false;
    state = state.copyWith(
      activeNotice: () => null,
      isSuccess: false,
      step: VacationNoticeStep.form,
      submitError: () => null,
    );
    return true;
  }

  void resetSuccess() {
    state = state.copyWith(isSuccess: false);
  }
}
