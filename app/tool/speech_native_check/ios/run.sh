#!/bin/sh
# Biên dịch SpeechToTextPlugin.swift thật với bản giả của Speech / AVFoundation rồi chạy các ca nhiều lượt nghe. Dùng: sh run.sh [swiftc]
# Chạy trên Linux hoặc máy Mac có Swift; không thay được việc dựng bằng Xcode và thử trên iPhone.
set -e
cd "$(dirname "$0")"
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
sed -e '/^import /d' -e '/^  import /d' -e 's/#if os(iOS)/#if true/' -e 's/#if os(OSX)/#if false/' \
  -e 's/error as NSError?/error as? NSError/' -e 's/^public class/class/' -e 's/^  public /  /' \
  ${PLUGIN:-../../../third_party/speech_to_text/darwin/speech_to_text/Sources/speech_to_text/SpeechToTextPlugin.swift} > "$out/plugin.swift"
sed -i.bak '1i import Foundation' "$out/plugin.swift"
"${1:-swiftc}" -swift-version 5 -Onone -o "$out/check" "$out/plugin.swift" stubs.swift main.swift
"$out/check"
