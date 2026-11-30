import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'onepe_sdk.dart';

/// Printers of this device: the OnePe POS built-in 2" printer (OnePe SDK, [OnePeSdk.print]) and
/// Bluetooth ESC/POS printers (MainActivity → PrinterChannel).
class DevicePrinter {
  static const _ch = MethodChannel('onepe/printer');

  static Future<String> _call(String method, [Map<String, Object?>? args]) async {
    try {
      return await _ch.invokeMethod<String>(method, args) ?? 'ok';
    } on PlatformException catch (e) {
      throw e.message ?? e.code;
    } on MissingPluginException {
      throw 'This printer is only available in the Android app';
    }
  }

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// True on a OnePe POS (built-in printer reachable through the OnePe SDK).
  static Future<bool> isOnePePos() async {
    if (!_android) return false;
    try {
      return (await OnePeSdk.getStatus()).printerError != 'PRINTER_NOT_AVAILABLE';
    } on Object {
      return false;
    }
  }

  /// Prints a PDF silently on the OnePe POS 2" printer (58 mm roll; wider pages are fitted to the roll).
  static Future<void> printOnePe(Uint8List pdf) async {
    if (!_android) throw 'The OnePe printer is only available in the app installed on the OnePe POS';
    try {
      await OnePeSdk.print(pdf);
    } on OnePeException catch (e) {
      throw e.message;
    } on MissingPluginException {
      throw 'OnePe SDK not available in this build';
    }
  }

  /// Prints a PDF as an ESC/POS raster image on a paired Bluetooth printer.
  static Future<void> printBluetooth(String address, Uint8List pdf, int widthDots) =>
      _call('printBluetooth', {'address': address, 'pdf': pdf, 'width': widthDots});

  /// Paired (bonded) Bluetooth devices as {name, address}.
  static Future<List<Map<String, String>>> pairedPrinters() async {
    try {
      final list = await _ch.invokeListMethod<Map>('pairedDevices') ?? const [];
      return [for (final m in list) m.map((k, v) => MapEntry('$k', '$v'))];
    } on PlatformException catch (e) {
      throw e.message ?? e.code;
    } on MissingPluginException {
      throw 'Bluetooth printers are only available in the Android app';
    }
  }
}

/// OnePe payment invocation: hands the bill PDF to the OnePe payment app on the same POS through the
/// OnePe SDK ([OnePeSdk.invokePayment]). OnePe reads the total from the bill and opens its payment screen
/// (UPI QR / card / cash). Success means OnePe took the bill, not that the customer has paid.
class OnePePay {
  static Future<void> collect(Uint8List pdf, {required String billNo}) async {
    if (!DevicePrinter._android) throw 'OnePe payment works only in the app installed on the OnePe POS';
    try {
      await OnePeSdk.invokePayment(pdf);
    } on OnePeException catch (e) {
      throw switch (e.code) {
        'ONEPE_NOT_INSTALLED' => 'OnePe app is not installed on this POS',
        'ONEPE_NOT_RUNNING' || 'FAST_COLLECT_MODE' => 'Open the OnePe app (Fast Collect off) and send the bill again',
        'PAYMENT_IN_PROGRESS' => 'A payment is already in progress on OnePe – finish it, then send bill $billNo again',
        _ => e.message,
      };
    } on MissingPluginException {
      throw 'OnePe SDK not available in this build';
    }
  }
}
