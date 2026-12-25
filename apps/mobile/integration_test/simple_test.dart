import 'package:archipelago/src/rust/api/simple.dart';
import 'package:archipelago/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async => await RustLib.init());

  test('Rust bridge works', () {
    final info = coreInfoJson();
    expect(info, contains('archipelago-core'));
    expect(ping(input: 'test'), 'pong: test');
  });
}
