import { compile } from 'json-schema-to-typescript';
import { format, resolveConfig } from 'prettier';
import fs from 'node:fs';
import path from 'node:path';

function dartTypes(root, banner) {
  const lines = [banner, "part of 'surface.dart';"];
  function type(node) {
    if (node.title) return node.title;
    if (node.items) return 'List<' + type(node.items) + '>';
    if (node.anyOf) {
      const variants = new Set(node.anyOf.map(type));
      return variants.size === 1 ? [...variants][0] : 'Object?';
    }
    if (node.type === 'null') return 'Object?';
    // An object with no listed properties is free JSON data.
    if (node.type === 'object' && !node.properties) return 'Map<String, dynamic>';
    if (node.type === 'number') return 'num';
    if (node.type === 'integer') return 'int';
    if (node.type === 'boolean') return 'bool';
    return typeof node.const === 'number' ? 'int' : 'String';
  }
  function parse(node, source) {
    if (node.title) return node.title + '.parse(' + source + ')';
    if (node.items) {
      const prefix = [source, node.minItems, node.maxItems];
      if (node.items.anyOf) {
        const options = node.items.anyOf.map((rule) => '          (value) => ' + parse(rule, 'value') + ',');
        return [
          '_list(',
          ...prefix.map((arg) => '        ' + arg + ','),
          '        (item) => _choice(item, [',
          ...options,
          '        ]),',
          '      )'
        ].join('\n');
      }
      return '_list(' + prefix.join(', ') + ', (item) => ' + parse(node.items, 'item') + ')';
    }
    if (node.anyOf) {
      const options = node.anyOf.map((rule) => '(value) => ' + parse(rule, 'value'));
      const short = '_choice(' + source + ', [' + options.join(', ') + '])';
      if (short.length <= 100) return short;
      const lines = options.map((option) => '        ' + option + ',');
      return ['_choice(' + source + ', [', ...lines, '      ])'].join('\n');
    }
    if (node.type === 'number' || node.type === 'integer') {
      const bounds = [node.minimum ?? 'null', node.maximum ?? 'null'].join(', ');
      return node.type === 'integer'
        ? '_number(' + source + ', ' + bounds + ', integer: true).toInt()'
        : '_number(' + source + ', ' + bounds + ')';
    }
    if (node.type === 'boolean') return '_boolean(' + source + ')';
    if (node.type === 'object' && !node.properties) return '_json(' + source + ')';
    if (node.type === 'null') return '_literal(' + source + ', null)';
    if ('const' in node)
      return '_literal(' + source + ', ' + (typeof node.const === 'number' ? node.const : "'" + node.const + "'") + ')';
    const args = [source, node.minLength, node.maxLength, "r'" + (node.pattern ?? '') + "'"];
    const short = '_string(' + args.join(', ') + ')';
    // A field's line has six spaces before it and a comma after: past 120 columns, wrap it as dart format does.
    if (short.length <= 113) return short;
    return ['_string(', ...args.map((arg) => '        ' + arg + ','), '      )'].join('\n');
  }
  const emitted = new Set();
  function emit(node, base) {
    if (node.items) return emit(node.items);
    if (node.anyOf) return node.anyOf.forEach((option) => emit(option));
    if (!node.title || emitted.has(node.title)) return;
    emitted.add(node.title);
    const name = node.title;
    if (node.oneOf) {
      lines.push(
        '',
        'sealed class ' + name + ' {',
        '  String get id;',
        '',
        '  static ' + name + ' parse(Object? value) => switch (value) {'
      );
      for (const option of node.oneOf)
        lines.push(
          "    {'component': '" + option.properties.component.const + "'} => " + option.title + '.parse(value),'
        );
      lines.push("    _ => throw const FormatException('Unknown component'),", '  };', '}');
      for (const option of node.oneOf) emit(option, name);
      return;
    }
    const keys = Object.keys(node.properties);
    // Only a list may be left out, by definitions saved before it existed: it then reads as empty.
    const optional = keys.filter((key) => !node.required.includes(key));
    const required = keys.filter((key) => !optional.includes(key));
    if (
      node.additionalProperties !== false ||
      required.join() !== node.required.join() ||
      optional.some((key) => !node.properties[key].items)
    )
      throw new Error('Expected closed, required fields');
    lines.push('', 'final class ' + name + (base ? ' implements ' + base : '') + ' {');
    for (const key of keys) {
      if (base && key === 'id') lines.push('  @override');
      lines.push('  final ' + type(node.properties[key]) + ' ' + key + ';');
    }
    const constructor = '  const ' + name + '._(';
    const fields = keys.map((key) => 'this.' + key);
    const compact = constructor + fields.join(', ') + ');';
    lines.push('');
    if (compact.length <= 120) lines.push(compact);
    else lines.push(constructor, ...fields.map((field) => '    ' + field + ','), '  );');
    lines.push(
      '',
      '  static ' + name + ' parse(Object? value) {',
      '    final map = _object(value, ' +
        [required.length, ...optional.map((key) => "_present(value, '" + key + "')")].join(' + ') +
        ');',
      '    return ' + name + '._('
    );
    const args = keys.map((key) => {
      const read = parse(node.properties[key], "map['" + key + "']");
      if (!optional.includes(key)) return read;
      // As dart format lays out a conditional: the list's own lines move six spaces in.
      const nested = read.replaceAll('\n', '\n      ');
      return ["map.containsKey('" + key + "')", '          ? ' + nested, '          : const []'].join('\n');
    });
    const short = lines.at(-1) + args.join(', ') + ');';
    if (short.length <= 120) lines[lines.length - 1] = short;
    else lines.push(...args.map((arg) => '      ' + arg + ','), '    );');
    lines.push('  }', '}');
    for (const key of keys) emit(node.properties[key]);
  }
  emit(root);
  return lines.join('\n') + '\n';
}
export async function generateSurface(schemaDir, name = 'surface') {
  const banner = `// Generated from ${name}.schema.json by pnpm run codegen.`;
  const schema = JSON.parse(fs.readFileSync(path.join(schemaDir, `${name}.schema.json`), 'utf8'));
  const ts = path.resolve(schemaDir, `../../pcp-ts/src/${name}.ts`);
  const dart = path.resolve(schemaDir, `../../pi_frame_protocol/lib/src/${name}.g.dart`);
  const types = await compile(schema, schema.title, { bannerComment: banner, maxItems: -1 });
  const source = await format(types + `\nexport const ${name}Schema = ` + JSON.stringify(schema) + ' as const;', {
    ...(await resolveConfig(ts)),
    parser: 'typescript'
  });
  for (const [file, expected] of [
    [ts, source],
    [dart, dartTypes(schema, banner)]
  ]) {
    if (process.argv.includes('--write')) fs.writeFileSync(file, expected);
    else if (
      !fs.existsSync(file) ||
      fs.readFileSync(file, 'utf8').replaceAll('\r\n', '\n') !== expected.replaceAll('\r\n', '\n')
    )
      throw new Error('Run pnpm run codegen to update ' + file);
  }
}
