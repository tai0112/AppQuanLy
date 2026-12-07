#!/usr/bin/env python3
"""Kiểm tra cấu hình widget iOS trong Runner.xcodeproj mà KHÔNG cần Xcode (chạy được trên Linux / CI).

Kiểm tra:
  - project.pbxproj phân tích được (cú pháp OpenStep plist), mọi ID được tham chiếu đều tồn tại
  - có target LHTWidget kiểu app-extension, bundle id vn.lht.lintin.LHTWidget, đủ Debug/Release/Profile
  - Runner phụ thuộc LHTWidget và nhúng LHTWidget.appex (Embed Foundation Extensions, dstSubfolderSpec 13)
    TRƯỚC pha "Thin Binary" của Flutter (tránh lỗi vòng phụ thuộc khi build)
  - phiên bản extension lấy từ FLUTTER_BUILD_NAME / FLUTTER_BUILD_NUMBER (khớp Runner, kể cả --build-name/--build-number)
  - entitlements của Runner và LHTWidget đều có App Group group.vn.lht.money
  - Info.plist extension: NSExtensionPointIdentifier = com.apple.widgetkit-extension
  - Runner bundle id giữ nguyên vn.lht.lintin, URL scheme lhtmoney đã khai báo
Thoát mã 1 nếu có lỗi.
"""
import plistlib
import re
import sys
from pathlib import Path

IOS = Path(__file__).resolve().parent.parent
PBX = IOS / 'Runner.xcodeproj' / 'project.pbxproj'
APP_ID = 'vn.lht.lintin'
EXT_ID = 'vn.lht.lintin.LHTWidget'
GROUP = 'group.vn.lht.money'


class Parser:
    """Bộ phân tích tối giản cho định dạng OpenStep (ASCII) plist của Xcode."""

    TOKEN = re.compile(r'"(?:[^"\\]|\\.)*"|[A-Za-z0-9_$./:+\-<>@\[\]*]+|[{}()=;,]')

    def __init__(self, text):
        text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
        text = re.sub(r'^//.*$', '', text, flags=re.M)
        self.toks = self.TOKEN.findall(text)
        self.i = 0

    def peek(self):
        return self.toks[self.i]

    def take(self, expect=None):
        t = self.toks[self.i]
        if expect is not None and t != expect:
            raise ValueError(f'mong đợi {expect!r}, gặp {t!r} tại token {self.i}')
        self.i += 1
        return t

    def value(self):
        t = self.peek()
        if t == '{':
            self.take('{')
            d = {}
            while self.peek() != '}':
                k = self.atom(self.take())
                self.take('=')
                d[k] = self.value()
                self.take(';')
            self.take('}')
            return d
        if t == '(':
            self.take('(')
            arr = []
            while self.peek() != ')':
                arr.append(self.value())
                if self.peek() == ',':
                    self.take(',')
            self.take(')')
            return arr
        return self.atom(self.take())

    @staticmethod
    def atom(t):
        if t.startswith('"'):
            return bytes(t[1:-1], 'utf-8').decode('unicode_escape').encode('latin-1').decode('utf-8')
        return t


def main():
    errors = []

    def check(cond, msg):
        if not cond:
            errors.append(msg)

    root = Parser(PBX.read_text(encoding='utf-8')).value()
    objs = root['objects']

    # Mọi chuỗi 24 ký tự hex trong giá trị phải trỏ tới object có thật
    def walk(v, where):
        if isinstance(v, dict):
            for k, x in v.items():
                walk(x, f'{where}.{k}')
        elif isinstance(v, list):
            for x in v:
                walk(x, where)
        elif isinstance(v, str) and re.fullmatch(r'[0-9A-F]{24}', v):
            check(v in objs, f'ID {v} được tham chiếu ở {where} nhưng không tồn tại')

    for oid, o in objs.items():
        walk({k: x for k, x in o.items() if k != 'remoteGlobalIDString'}, oid)

    targets = {o['name']: (oid, o) for oid, o in objs.items() if o.get('isa') == 'PBXNativeTarget'}
    check('LHTWidget' in targets, 'thiếu target LHTWidget')
    check('Runner' in targets, 'thiếu target Runner')
    if errors:
        return report(errors)
    wid, widget = targets['LHTWidget']
    _, runner = targets['Runner']
    check(widget.get('productType') == 'com.apple.product-type.app-extension', 'LHTWidget phải là app-extension')
    product = objs[widget['productReference']]
    check(product.get('path') == 'LHTWidget.appex', 'sản phẩm extension phải là LHTWidget.appex')

    project = next(o for o in objs.values() if o.get('isa') == 'PBXProject')
    check(wid in project['targets'], 'LHTWidget chưa nằm trong danh sách targets của project')

    def configs(target):
        return {objs[c]['name']: objs[c]['buildSettings'] for c in objs[target['buildConfigurationList']]['buildConfigurations']}

    wcfg, rcfg = configs(widget), configs(runner)
    for name in ('Debug', 'Release', 'Profile'):
        check(name in wcfg, f'LHTWidget thiếu cấu hình {name}')
        w = wcfg.get(name, {})
        check(w.get('PRODUCT_BUNDLE_IDENTIFIER') == EXT_ID, f'{name}: bundle id extension phải là {EXT_ID}')
        check(w.get('CODE_SIGN_ENTITLEMENTS') == 'LHTWidget/LHTWidget.entitlements', f'{name}: thiếu entitlements extension')
        check(w.get('INFOPLIST_FILE') == 'LHTWidget/Info.plist', f'{name}: Info.plist extension sai')
        check(w.get('APPLICATION_EXTENSION_API_ONLY') == 'YES', f'{name}: cần APPLICATION_EXTENSION_API_ONLY = YES')
        check(w.get('SKIP_INSTALL') == 'YES', f'{name}: cần SKIP_INSTALL = YES')
        check(w.get('MARKETING_VERSION') == '$(FLUTTER_BUILD_NAME)', f'{name}: MARKETING_VERSION phải theo FLUTTER_BUILD_NAME')
        check(w.get('CURRENT_PROJECT_VERSION') == '$(FLUTTER_BUILD_NUMBER)', f'{name}: CURRENT_PROJECT_VERSION phải theo FLUTTER_BUILD_NUMBER')
        r = rcfg.get(name, {})
        check(r.get('PRODUCT_BUNDLE_IDENTIFIER') == APP_ID, f'{name}: bundle id Runner phải giữ {APP_ID}')
        check(r.get('CODE_SIGN_ENTITLEMENTS') == 'Runner/Runner.entitlements', f'{name}: Runner thiếu entitlements')
        check(w.get('IPHONEOS_DEPLOYMENT_TARGET', '15.5') == '15.5', f'{name}: không nâng iOS tối thiểu của extension')

    # Nguồn Swift thuộc đúng target
    def phase_files(target, isa):
        out = []
        for ph in target['buildPhases']:
            p = objs[ph]
            if p['isa'] == isa:
                out += [objs[objs[f]['fileRef']].get('path') for f in p['files']]
        return out

    srcs = phase_files(widget, 'PBXSourcesBuildPhase')
    check('LHTWidget.swift' in srcs and 'LHTWidgetData.swift' in srcs, f'nguồn Swift của LHTWidget thiếu: {srcs}')
    check('LHTWidget.swift' not in phase_files(runner, 'PBXSourcesBuildPhase'), 'LHTWidget.swift không được nằm trong Runner')

    # Runner nhúng extension, trước Thin Binary
    names = [objs[p].get('name', objs[p]['isa']) for p in runner['buildPhases']]
    embed = [objs[p] for p in runner['buildPhases'] if objs[p]['isa'] == 'PBXCopyFilesBuildPhase' and objs[p].get('dstSubfolderSpec') == '13']
    check(len(embed) == 1, 'Runner phải có đúng một pha nhúng extension (dstSubfolderSpec 13)')
    if embed:
        files = [objs[objs[f]['fileRef']].get('path') for f in embed[0]['files']]
        check(files == ['LHTWidget.appex'], f'pha nhúng phải chứa LHTWidget.appex, đang có {files}')
        check(names.index(embed[0]['name']) < names.index('Thin Binary'), 'pha nhúng extension phải đứng trước "Thin Binary"')
    deps = [objs[d]['target'] for d in runner['dependencies']]
    check(wid in deps, 'Runner chưa phụ thuộc LHTWidget')

    # Entitlements + Info.plist
    for ent in (IOS / 'Runner' / 'Runner.entitlements', IOS / 'LHTWidget' / 'LHTWidget.entitlements'):
        try:
            groups = plistlib.loads(ent.read_bytes()).get('com.apple.security.application-groups', [])
            check(groups == [GROUP], f'{ent.name}: App Group phải là [{GROUP}], đang {groups}')
        except Exception as e:  # noqa: BLE001
            errors.append(f'{ent.name}: không đọc được ({e})')
    info = plistlib.loads((IOS / 'LHTWidget' / 'Info.plist').read_bytes())
    check(info.get('NSExtension', {}).get('NSExtensionPointIdentifier') == 'com.apple.widgetkit-extension', 'Info.plist extension: sai NSExtensionPointIdentifier')
    check(info.get('CFBundleShortVersionString') == '$(FLUTTER_BUILD_NAME)', 'Info.plist extension: version phải theo FLUTTER_BUILD_NAME')
    check(info.get('CFBundleVersion') == '$(FLUTTER_BUILD_NUMBER)', 'Info.plist extension: build phải theo FLUTTER_BUILD_NUMBER')
    app = plistlib.loads((IOS / 'Runner' / 'Info.plist').read_bytes())
    schemes = [s for t in app.get('CFBundleURLTypes', []) for s in t.get('CFBundleURLSchemes', [])]
    check('lhtmoney' in schemes, 'Runner Info.plist chưa khai báo URL scheme lhtmoney')
    check(app.get('FlutterDeepLinkingEnabled') is False, 'FlutterDeepLinkingEnabled phải false (home_widget xử lý lhtmoney://, tránh go_router xử lý trùng)')
    return report(errors)


def report(errors):
    if errors:
        print('KIỂM TRA WIDGET iOS: THẤT BẠI')
        for e in errors:
            print(' -', e)
        return 1
    print('KIỂM TRA WIDGET iOS: ĐẠT (project, target, nhúng, phiên bản, entitlements, Info.plist, URL scheme)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
