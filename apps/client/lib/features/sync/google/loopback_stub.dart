import 'loopback_receiver.dart';

/// Whether this platform can receive a loopback redirect.
const loopbackSupported = false;

Future<LoopbackReceiver> openLoopback({
  required String successPage,
  required String failurePage,
}) => throw UnsupportedError('Loopback sign-in needs dart:io.');
