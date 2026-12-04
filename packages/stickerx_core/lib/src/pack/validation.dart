import 'package:meta/meta.dart';

enum IssueSeverity { error, warning, info }

/// One problem found while validating a pack for an export target.
@immutable
class ValidationIssue {
  const ValidationIssue(this.severity, this.code, this.message, {this.stickerId});
  final IssueSeverity severity;

  /// Stable machine code, e.g. `too_few_stickers`.
  final String code;
  final String message;

  /// The sticker the issue concerns, if any.
  final String? stickerId;

  bool get isError => severity == IssueSeverity.error;

  @override
  String toString() =>
      '[${severity.name}] $code: $message${stickerId == null ? '' : ' ($stickerId)'}';
}

@immutable
class ValidationReport {
  const ValidationReport(this.issues);
  final List<ValidationIssue> issues;

  bool get canExport => !issues.any((i) => i.isError);
  Iterable<ValidationIssue> get errors => issues.where((i) => i.isError);
  Iterable<ValidationIssue> get warnings =>
      issues.where((i) => i.severity == IssueSeverity.warning);
  bool has(String code) => issues.any((i) => i.code == code);
}
