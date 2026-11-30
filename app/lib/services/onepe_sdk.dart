// OnePe SDK for Flutter: copy this file into your app (e.g. lib/onepe_sdk.dart).
//
// It talks to the bridge built into onepe-printer-sdk-1.0.0.aar. Android setup (once):
//   1. android/app/libs/onepe-printer-sdk-1.0.0.aar
//      android/app/build.gradle(.kts): implementation(files("libs/onepe-printer-sdk-1.0.0.aar"))
//   2. MainActivity:
//        override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
//            super.configureFlutterEngine(flutterEngine)
//            flutterEngine.plugins.add(OnePeFlutterPlugin())
//        }
//
// Three independent functions:
//   OnePeSdk.print          prints a PDF, image or HTML on the POS 2" printer (silent).
//   OnePeSdk.invokePayment  hands a bill to the OnePe app for payment. Never prints.
//   OnePeSdk.getStatus      optional readiness check.
// Failures throw OnePeException.

import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel('onepe_sdk');

/// How a page is fitted to the 2" roll.
enum Fit {
  /// Default: content up to 48 mm wide (a 2" document) prints at its true size; wider pages
  /// (A4, 3") are trimmed and scaled to the roll.
  auto,

  /// Always trim and scale to the full roll width.
  fitWidth,

  /// Never scale.
  trueSize,
}

class PrintOptions {
  /// Number of copies, 1..10.
  final int copies;

  /// Footer under each copy, e.g. "Customer copy" → "--- CUSTOMER COPY ---".
  final String? copyLabel;

  /// 0 (light) .. 4 (dark).
  final int darkness;

  /// Blank paper after the job, in dots (8 dots = 1 mm).
  final int feedAfter;

  /// Black/white cut-off 1..254.
  final int threshold;
  final Fit fit;

  /// Remove blank space at the top and bottom of each page.
  final bool trimTopBottom;

  /// HTML only: CSS px that fill the 48 mm print width (182 = 48 mm at 96 px/inch).
  final int htmlCssWidth;

  const PrintOptions({
    this.copies = 1,
    this.copyLabel,
    this.darkness = 0,
    this.feedAfter = 100,
    this.threshold = 180,
    this.fit = Fit.auto,
    this.trimTopBottom = true,
    this.htmlCssWidth = 182,
  });

  Map<String, dynamic> toMap() => {
        'copies': copies,
        if (copyLabel != null) 'copyLabel': copyLabel,
        'darkness': darkness,
        'feedAfter': feedAfter,
        'threshold': threshold,
        'fit': fit.name,
        'trimTopBottom': trimTopBottom,
        'htmlCssWidth': htmlCssWidth,
      };
}

/// Why print / invokePayment failed. [message] is safe to show to the cashier.
///
/// [code]: PAPER_OUT, OVERHEAT, PRINTER_BUSY, PRINTER_FAULT, PRINTER_NOT_AVAILABLE,
/// RENDER_FAILED, INVALID_INPUT, ONEPE_NOT_INSTALLED, ONEPE_NOT_RUNNING, ONEPE_STARTING,
/// FAST_COLLECT_MODE, PAYMENT_IN_PROGRESS, BILL_READ_ERROR, NO_RESPONSE, ERROR.
class OnePeException implements Exception {
  final String code;
  final String message;

  /// Raw printer return code when the printer reported one, else 0.
  final int deviceCode;

  const OnePeException(this.code, this.message, [this.deviceCode = 0]);

  @override
  String toString() => 'OnePeException($code, $message)';
}

class OnePeStatus {
  final bool printerReady;

  /// Error code when the printer is not ready (e.g. PAPER_OUT), else null.
  final String? printerError;
  final String printerMessage;
  final bool paymentReady;

  /// Error code when OnePe cannot take a bill now (e.g. ONEPE_NOT_RUNNING), else null.
  final String? paymentError;
  final String paymentMessage;

  const OnePeStatus(this.printerReady, this.printerError, this.printerMessage,
      this.paymentReady, this.paymentError, this.paymentMessage);

  @override
  String toString() =>
      'OnePeStatus(printer: ${printerError ?? 'READY'}, payment: ${paymentError ?? 'READY'})';
}

class OnePeSdk {
  OnePeSdk._();

  static Future<String> version() async =>
      '${await _channel.invokeMethod('version')}';

  /// Prints a document on the POS 2" printer. [source] is one of:
  ///
  /// * `String` file path: PDF, PNG, JPG or HTML file (format detected from the content);
  /// * `String` HTML (starts with `<`);
  /// * `String` data URI: `data:application/pdf;base64,...`;
  /// * `Uint8List`: PDF, PNG, JPG or HTML bytes.
  ///
  /// A 2" (58 mm) document prints exactly as designed; wider pages are fitted to the roll.
  /// Throws [OnePeException] on failure (e.g. PAPER_OUT).
  static Future<void> print(Object source,
      {PrintOptions options = const PrintOptions()}) async {
    await _call('print', {..._source(source), 'options': options.toMap()});
  }

  /// Hands the bill (PDF, JPG or PNG: path, data URI or bytes) to the OnePe app on this
  /// device. OnePe reads the amount and opens its payment screen (UPI QR / card / cash).
  ///
  /// Returns OnePe's reply. Success means OnePe took the bill and is showing the payment
  /// screen, not that the customer has paid. Throws [OnePeException] on failure
  /// (e.g. PAYMENT_IN_PROGRESS). Never prints, never resends by itself.
  static Future<String> invokePayment(Object bill) async =>
      '${await _call('invokePayment', _source(bill))}';

  /// Optional: is the printer ready, can OnePe take a bill now? Prints and sends nothing.
  static Future<OnePeStatus> getStatus() async {
    final m = Map<String, dynamic>.from(
        (await _channel.invokeMethod('getStatus')) as Map? ?? const {});
    return OnePeStatus(
      m['printerReady'] == true,
      m['printerError'] as String?,
      '${m['printerMessage'] ?? ''}',
      m['paymentReady'] == true,
      m['paymentError'] as String?,
      '${m['paymentMessage'] ?? ''}',
    );
  }

  static Map<String, dynamic> _source(Object source) {
    if (source is Uint8List) return {'bytes': source};
    if (source is String) return {'source': source};
    throw ArgumentError('source must be a String (path, HTML, data URI) or Uint8List');
  }

  static Future<Object?> _call(String method, Map<String, dynamic> args) async {
    try {
      return await _channel.invokeMethod(method, args);
    } on PlatformException catch (e) {
      throw OnePeException(e.code, e.message ?? e.code,
          e.details is int ? e.details as int : 0);
    }
  }
}
