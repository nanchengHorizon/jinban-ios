"""Static source checks only. Does not compile Swift or execute XCTest."""
from pathlib import Path
import argparse
import json
import plistlib
import re
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]


def main():
    args = argparse.ArgumentParser()
    args.add_argument('--swift-syntax', action='store_true',
                      help='Requires tree-sitter and tree-sitter-swift in the Python environment')
    options = args.parse_args()
    counts = {}
    for suffix in ('.plist', '.xcprivacy'):
        paths = list(ROOT.rglob('*' + suffix))
        for path in paths:
            plistlib.loads(path.read_bytes())
        counts[suffix] = len(paths)
    for suffix in ('.xcscheme', '.xcworkspacedata'):
        paths = list(ROOT.rglob('*' + suffix))
        for path in paths:
            ET.parse(path)
        counts[suffix] = len(paths)
    paths = list((ROOT / 'Jinban/Resources').rglob('*.json'))
    for path in paths:
        value = json.loads(path.read_text(encoding='utf-8'))
        for entry in value.get('images', []):
            assert (path.parent / entry['filename']).is_file(), entry['filename']
    counts['asset_json'] = len(paths)
    pbx = (ROOT / 'Jinban.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
    declarations = re.findall(r'^\s*([A-F0-9]{24}) = \{', pbx, re.M)
    references = set(re.findall(r'\b[A-F0-9]{24}\b', pbx))
    assert len(declarations) == len(set(declarations)), 'Duplicate PBX object IDs'
    assert references == set(declarations), 'Unresolved PBX object IDs'
    app_swift = list((ROOT / 'Jinban').rglob('*.swift'))
    ui_swift = list((ROOT / 'JinbanUITests').rglob('*.swift'))
    for path in app_swift + ui_swift:
        assert f'path = "{path.name}";' in pbx, f'Missing source reference: {path.name}'
    scheme = ET.parse(ROOT / 'Jinban.xcodeproj/xcshareddata/xcschemes/Jinban.xcscheme')
    for node in scheme.iter('BuildableReference'):
        assert node.attrib['BlueprintIdentifier'] in references, 'Unknown Scheme target'
    counts['pbx_objects'] = len(declarations)
    counts['app_swift'] = len(app_swift)
    counts['ui_test_swift'] = len(ui_swift)
    all_swift = app_swift + ui_swift + list((ROOT / 'Packages').rglob('*.swift'))
    if options.swift_syntax:
        from tree_sitter import Language, Parser
        import tree_sitter_swift
        parser = Parser(Language(tree_sitter_swift.language()))
        for path in all_swift:
            tree = parser.parse(path.read_bytes())
            stack = [tree.root_node]
            while stack:
                node = stack.pop()
                assert node.type != 'ERROR' and not node.is_missing, f'{path.relative_to(ROOT)}:{node.start_point} {node.type}'
                stack.extend(node.children)
        counts['swift_syntax_files'] = len(all_swift)
    print(json.dumps({'static_checks': 'passed', 'counts': counts,
                      'swift_build': 'not_run', 'xctest': 'not_run'}, indent=2))


if __name__ == '__main__':
    main()
