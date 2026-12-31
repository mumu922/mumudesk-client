import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/platform_model.dart';

class PrinterOptions {
  String action;
  List<String> printerNames;
  String printerName;

  PrinterOptions(
      {required this.action,
      required this.printerNames,
      required this.printerName});

  static PrinterOptions load() => resolve(
        bind.mainGetLocalOption(key: kKeyPrinterIncomingJobAction),
        bind.mainGetLocalOption(key: kKeyPrinterSelected),
        getPrinterNames(),
      );

  // Reading settings must not redirect a job or change future auto-printing.
  static PrinterOptions resolve(
      String action, String selectedPrinterName, List<String> printerNames) {
    if (![
      kValuePrinterIncomingJobDismiss,
      kValuePrinterIncomingJobDefault,
      kValuePrinterIncomingJobSelected
    ].contains(action)) {
      action = kValuePrinterIncomingJobDismiss;
    }
    return PrinterOptions(
        action: action,
        printerNames: printerNames,
        printerName: selectedPrinterName);
  }
}
