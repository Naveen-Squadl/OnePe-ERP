import 'dart:typed_data';

import '../../../services/device_printer.dart';
import '../../../services/print_service.dart';
import '../../../services/printer_config.dart';

/// What happens to a bill after "Print Bill" in the cart (no pop-up): it is printed, and with OnePe payment
/// invocation on (paid sales only) handed to the OnePe app too.
enum BillAction {
  print(true, false),
  printAndCollect(true, true);

  final bool prints, collects;
  const BillAction(this.prints, this.collects);
}

/// Prints the bill on the bill printer and hands the PDF to the OnePe app, both at the same time (the OnePe SDK
/// handles them independently); one failing doesn't stop the other.
/// Returns the error messages; an empty list means everything went through.
Future<List<String>> runBillAction(BillAction action, Uint8List pdf, {required String billNo}) async {
  final errors = <String>[];
  Future<void> attempt(String what, Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      errors.add('$what: $e');
    }
  }

  await Future.wait([
    if (action.prints) attempt('Print', () => PrintService.output(pdf, name: 'Bill_$billNo', paper: PrinterConfig.bill.paper)),
    if (action.collects) attempt('OnePe', () => OnePePay.collect(pdf, billNo: billNo)),
  ]);
  return errors;
}
