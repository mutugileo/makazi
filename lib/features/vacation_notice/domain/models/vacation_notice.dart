import 'package:flutter/foundation.dart';

enum VacationNoticeStatus {
  submitted('Submitted', 'Signed by you — awaiting landlord signature'),
  countersigned('Countersigned', 'Signed by both you and your landlord'),
  inspectionScheduled('Inspection Scheduled', 'Move-out inspection confirmed'),
  completed('Completed', 'Move-out completed & deposit settled'),
  withdrawn('Withdrawn', 'Notice cancelled by tenant'),
  declined('Declined', 'Notice declined by management');

  const VacationNoticeStatus(this.label, this.description);
  final String label;
  final String description;

  static VacationNoticeStatus fromWire(String value) => switch (value) {
    'pending_landlord' => VacationNoticeStatus.submitted,
    'countersigned' => VacationNoticeStatus.countersigned,
    'inspection_scheduled' => VacationNoticeStatus.inspectionScheduled,
    'completed' => VacationNoticeStatus.completed,
    'withdrawn' => VacationNoticeStatus.withdrawn,
    'declined' => VacationNoticeStatus.declined,
    _ => VacationNoticeStatus.submitted,
  };
}

@immutable
class VacationNotice {
  const VacationNotice({
    required this.id,
    required this.tenancyId,
    required this.unitTitle,
    required this.vacatingDate,
    required this.inspectionDate,
    required this.inspectionTimeSlot,
    required this.reason,
    this.reasonDetails,
    this.depositRefundPhone,
    required this.status,
    required this.submittedAt,
    this.tenantSignatureType,
    this.tenantSignatureData,
    this.tenantSignedAt,
    this.landlordSignatureType,
    this.landlordSignatureData,
    this.landlordSignedBy,
    this.landlordSignedAt,
    this.declineNote,
  });

  final String id;
  final String tenancyId;
  final String unitTitle;
  final String vacatingDate;
  final String inspectionDate;
  final String inspectionTimeSlot;
  final String reason;
  final String? reasonDetails;
  final String? depositRefundPhone;
  final VacationNoticeStatus status;
  final String submittedAt;
  final String? tenantSignatureType;
  final String? tenantSignatureData;
  final String? tenantSignedAt;
  final String? landlordSignatureType;
  final String? landlordSignatureData;
  final String? landlordSignedBy;
  final String? landlordSignedAt;
  final String? declineNote;

  bool get isActive =>
      status == VacationNoticeStatus.submitted ||
      status == VacationNoticeStatus.countersigned ||
      status == VacationNoticeStatus.inspectionScheduled;

  bool get isCountersigned => status == VacationNoticeStatus.countersigned;

  VacationNotice copyWith({
    String? id,
    String? tenancyId,
    String? unitTitle,
    String? vacatingDate,
    String? inspectionDate,
    String? inspectionTimeSlot,
    String? reason,
    String? reasonDetails,
    String? depositRefundPhone,
    VacationNoticeStatus? status,
    String? submittedAt,
    String? tenantSignatureType,
    String? tenantSignatureData,
    String? tenantSignedAt,
    String? landlordSignatureType,
    String? landlordSignatureData,
    String? landlordSignedBy,
    String? landlordSignedAt,
    String? declineNote,
  }) {
    return VacationNotice(
      id: id ?? this.id,
      tenancyId: tenancyId ?? this.tenancyId,
      unitTitle: unitTitle ?? this.unitTitle,
      vacatingDate: vacatingDate ?? this.vacatingDate,
      inspectionDate: inspectionDate ?? this.inspectionDate,
      inspectionTimeSlot: inspectionTimeSlot ?? this.inspectionTimeSlot,
      reason: reason ?? this.reason,
      reasonDetails: reasonDetails ?? this.reasonDetails,
      depositRefundPhone: depositRefundPhone ?? this.depositRefundPhone,
      status: status ?? this.status,
      submittedAt: submittedAt ?? this.submittedAt,
      tenantSignatureType: tenantSignatureType ?? this.tenantSignatureType,
      tenantSignatureData: tenantSignatureData ?? this.tenantSignatureData,
      tenantSignedAt: tenantSignedAt ?? this.tenantSignedAt,
      landlordSignatureType:
          landlordSignatureType ?? this.landlordSignatureType,
      landlordSignatureData:
          landlordSignatureData ?? this.landlordSignatureData,
      landlordSignedBy: landlordSignedBy ?? this.landlordSignedBy,
      landlordSignedAt: landlordSignedAt ?? this.landlordSignedAt,
      declineNote: declineNote ?? this.declineNote,
    );
  }
}
