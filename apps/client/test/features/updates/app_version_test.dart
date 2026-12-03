import 'package:flutter_test/flutter_test.dart';
import 'package:wcalendar/features/updates/domain/app_version.dart';

void main() {
  test('parses tags with and without v prefix and build metadata', () {
    expect(AppVersion.tryParse('v1.2.3'), const AppVersion(1, 2, 3));
    expect(AppVersion.tryParse('1.2.3'), const AppVersion(1, 2, 3));
    expect(AppVersion.tryParse('1.2.3+45'), const AppVersion(1, 2, 3));
  });

  test('rejects pre-releases and malformed versions', () {
    expect(AppVersion.tryParse('1.2.3-beta.1'), isNull);
    expect(AppVersion.tryParse('1.2'), isNull);
    expect(AppVersion.tryParse('latest'), isNull);
  });

  test('compares numerically, not lexically', () {
    expect(
      AppVersion.tryParse('0.10.0')! > AppVersion.tryParse('0.9.9')!,
      isTrue,
    );
    expect(
      AppVersion.tryParse('1.0.0')! > AppVersion.tryParse('0.99.99')!,
      isTrue,
    );
    expect(
      AppVersion.tryParse('0.1.1')! > AppVersion.tryParse('0.1.1')!,
      isFalse,
    );
  });
}
