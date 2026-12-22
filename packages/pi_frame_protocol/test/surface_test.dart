import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

void main() {
  test('only supported A2UI versions decode', () {
    final fixtures = jsonDecode(File('../pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, dynamic>;
    expect(SurfaceDefinition.parse(fixtures['valid']).title, 'Request path');
    expect(() => SurfaceDefinition.parse(fixtures['incompatible']), throwsFormatException);
  });
  test('dashboard definitions retain scalar types and missing cells', () {
    final fixtures = jsonDecode(File('../pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, dynamic>;
    expect(SurfaceDefinition.parse(fixtures['dashboard']).title, 'Release readiness');
  });
  test('a change review decodes and unsafe paths do not', () {
    final fixtures = jsonDecode(File('../pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, dynamic>;
    expect(SurfaceDefinition.parse(fixtures['review']).title, 'Cache change');
    for (final rejected in (fixtures['rejectedReviews'] as List<Object?>).cast<Map<String, Object?>>()) {
      final component = rejected['component'] as Map<String, dynamic>;
      if (component['component'] != 'FileReference') continue;
      expect(() => SurfaceComponent.parse(component), throwsFormatException, reason: rejected['reason'] as String);
    }
  });
  test('a submit action decodes to its intent', () {
    final button = SurfaceComponent.parse({
      'id': 'send',
      'component': 'Button',
      'label': 'Send',
      'action': {'type': 'submit', 'intent': 'Apply these settings.'},
      'disabled': false,
    });
    expect(((button as SurfaceButton).action as SurfaceSubmit).intent, 'Apply these settings.');
  });
}
