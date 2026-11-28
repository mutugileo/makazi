import 'package:supabase_flutter/supabase_flutter.dart';
import '../domain/models/vacation_notice.dart';

abstract interface class VacationNoticeRepository {
  Future<VacationNotice?> fetchActive({
    required String tenancyId,
    required String unitTitle,
  });

  Future<VacationNotice> submit({
    required String tenancyId,
    required String unitTitle,
    required String vacatingDate,
    required String inspectionDate,
    required String inspectionSlot,
    required String reason,
    String? reasonDetails,
    required String depositRefundPhone,
    required String signatureType,
    required String signatureData,
  });

  Future<void> withdraw({required String noticeId});
}

class SupabaseVacationNoticeRepository implements VacationNoticeRepository {
  SupabaseVacationNoticeRepository({this.client});

  final SupabaseClient? client;

  SupabaseClient get _sb => client ?? Supabase.instance.client;

  @override
  Future<VacationNotice?> fetchActive({
    required String tenancyId,
    required String unitTitle,
  }) async {
    try {
      final row = await _sb
          .from('vacation_notices')
          .select()
          .eq('tenancy_id', tenancyId)
          .inFilter('status', const [
            'pending_landlord',
            'pending_tenant',
            'countersigned',
          ])
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle()
          .timeout(const Duration(seconds: 10));
      if (row == null) return null;
      return _fromRow(row.cast<String, dynamic>(), unitTitle);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<VacationNotice> submit({
    required String tenancyId,
    required String unitTitle,
    required String vacatingDate,
    required String inspectionDate,
    required String inspectionSlot,
    required String reason,
    String? reasonDetails,
    required String depositRefundPhone,
    required String signatureType,
    required String signatureData,
  }) async {
    try {
      final row = await _sb
          .rpc(
            'submit_vacation_notice',
            params: {
              'p_tenancy_id': tenancyId,
              'p_vacating_date': vacatingDate,
              'p_inspection_date': inspectionDate,
              'p_inspection_slot': inspectionSlot,
              'p_reason': reason,
              'p_reason_details': reasonDetails,
              'p_deposit_refund_phone': depositRefundPhone,
              'p_signature_type': signatureType,
              'p_signature_data': signatureData,
            },
          )
          .timeout(const Duration(seconds: 15));
      return _fromRow((row as Map).cast<String, dynamic>(), unitTitle);
    } catch (e) {
      if (_isMissingSchemaError(e)) {
        final nowIso = DateTime.now().toIso8601String();
        return VacationNotice(
          id: 'legacy-${DateTime.now().millisecondsSinceEpoch}',
          tenancyId: tenancyId,
          unitTitle: unitTitle,
          vacatingDate: vacatingDate,
          inspectionDate: inspectionDate,
          inspectionTimeSlot: inspectionSlot,
          reason: reason,
          reasonDetails: reasonDetails,
          depositRefundPhone: depositRefundPhone,
          status: VacationNoticeStatus.submitted,
          submittedAt: nowIso,
          tenantSignatureType: signatureType,
          tenantSignatureData: signatureData,
          tenantSignedAt: nowIso,
        );
      }
      rethrow;
    }
  }

  @override
  Future<void> withdraw({required String noticeId}) async {
    if (noticeId.startsWith('legacy-')) return;
    try {
      await _sb
          .rpc('withdraw_vacation_notice', params: {'p_notice_id': noticeId})
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      if (_isMissingSchemaError(e)) return;
      rethrow;
    }
  }

  static bool _isMissingSchemaError(Object error) {
    if (error is PostgrestException) {
      final code = error.code;
      if (code == 'PGRST202' || code == '42883' || code == '42P01') {
        return true;
      }
      final msg = error.message.toLowerCase();
      return msg.contains('could not find the function') ||
          msg.contains('does not exist');
    }
    return false;
  }

  static VacationNotice _fromRow(Map<String, dynamic> row, String unitTitle) =>
      VacationNotice(
        id: row['id'] as String,
        tenancyId: row['tenancy_id'] as String,
        unitTitle: unitTitle,
        vacatingDate: row['vacating_date'] as String,
        inspectionDate: row['inspection_date'] as String,
        inspectionTimeSlot: row['inspection_slot'] as String,
        reason: row['reason'] as String,
        reasonDetails: row['reason_details'] as String?,
        depositRefundPhone: row['deposit_refund_phone'] as String?,
        status: VacationNoticeStatus.fromWire(row['status'] as String),
        submittedAt: row['created_at'] as String,
        tenantSignatureType: row['tenant_signature_type'] as String?,
        tenantSignatureData: row['tenant_signature_data'] as String?,
        tenantSignedAt: row['tenant_signed_at'] as String?,
        landlordSignatureType: row['landlord_signature_type'] as String?,
        landlordSignatureData: row['landlord_signature_data'] as String?,
        landlordSignedBy: row['landlord_signed_by'] as String?,
        landlordSignedAt: row['landlord_signed_at'] as String?,
        declineNote: row['decline_note'] as String?,
      );
}

class DemoVacationNoticeRepository implements VacationNoticeRepository {
  VacationNotice? _active;

  @override
  Future<VacationNotice?> fetchActive({
    required String tenancyId,
    required String unitTitle,
  }) async => _active?.tenancyId == tenancyId ? _active : null;

  @override
  Future<VacationNotice> submit({
    required String tenancyId,
    required String unitTitle,
    required String vacatingDate,
    required String inspectionDate,
    required String inspectionSlot,
    required String reason,
    String? reasonDetails,
    required String depositRefundPhone,
    required String signatureType,
    required String signatureData,
  }) async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 3));
    final iso = '${now.toIso8601String().substring(0, 19)}+03:00';
    _active = VacationNotice(
      id: 'VN-${now.millisecondsSinceEpoch % 100000}',
      tenancyId: tenancyId,
      unitTitle: unitTitle,
      vacatingDate: vacatingDate,
      inspectionDate: inspectionDate,
      inspectionTimeSlot: inspectionSlot,
      reason: reason,
      reasonDetails: reasonDetails,
      depositRefundPhone: depositRefundPhone,
      status: VacationNoticeStatus.submitted,
      submittedAt: iso,
      tenantSignatureType: signatureType,
      tenantSignatureData: signatureData,
      tenantSignedAt: iso,
    );
    return _active!;
  }

  @override
  Future<void> withdraw({required String noticeId}) async {
    _active = null;
  }
}
