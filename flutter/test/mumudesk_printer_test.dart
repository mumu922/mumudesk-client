import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/mumudesk_host.dart';
import 'package:flutter_hbb/models/printer_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A missing printer cannot redirect an approved job', () {
    final options = PrinterOptions.resolve(
        kValuePrinterIncomingJobSelected, 'Office', ['Archive']);
    expect(options.action, kValuePrinterIncomingJobSelected);
    expect(options.printerName, 'Office');
    expect(options.printerNames, isNot(contains(options.printerName)));
    expect(PrinterOptions.resolve('unknown', 'Office', []).action,
        kValuePrinterIncomingJobDismiss);
  });

  test('Windows printer registration does not imply adapter readiness', () {
    const response = '{"service":"running","startup":"auto","server":';
    expect(MuMuHostStatus.parse('$response{}}').printerAdapter, isNull);
    expect(
        MuMuHostStatus.parse('$response{"printerAdapter":false}}')
            .printerAdapter,
        isFalse);
    expect(
        MuMuHostStatus.parse('$response{"printerAdapter":true}}')
            .printerAdapter,
        isTrue);
  });
}
