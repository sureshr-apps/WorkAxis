import 'package:workaxis/core/time/business_time.dart';

/// What the employee is told after tracking was down from [from] to [to]
/// (clock times in the business time zone).
String interruptionMessage(DateTime from, DateTime to) =>
    'Location tracking was interrupted from ${_clock(from)} to ${_clock(to)} '
    '(phone off or app closed). Your manager can see this.';

String _clock(DateTime instant) {
  final local = instant.toUtc().add(kBusinessUtcOffset);
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}
