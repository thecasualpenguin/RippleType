#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
swiftc -swift-version 5 -g -parse-as-library Sources/{Models,Text,Engine,Stream,Microphone}.swift Tests/Checks.swift -o .build/checks
.build/checks
swiftc -swift-version 5 -g -parse-as-library Sources/{Models,Updates,UpdateInstaller}.swift Tests/UpdateChecks.swift -o .build/update-checks
.build/update-checks
swiftc -swift-version 5 -parse-as-library Sources/AppPresentation.swift Tests/WindowChecks.swift -o .build/window-checks
.build/window-checks
if [[ ${1:-} == --typing ]]; then
    fixture=.build/TypingFixture.app/Contents
    mkdir -p "$fixture/MacOS"
    printf '%s\n' '{ CFBundleIdentifier = "local.RippleType.TypingFixture"; CFBundleExecutable = TypingFixture; CFBundlePackageType = APPL; }' > "$fixture/Info.plist"
    plutil -convert xml1 "$fixture/Info.plist"
    swiftc -swift-version 5 -parse-as-library -D TYPING_HOST Tests/TypingFixture.swift -o "$fixture/MacOS/TypingFixture"
    codesign --force --sign - .build/TypingFixture.app
    swiftc -swift-version 5 -parse-as-library Sources/{Models,HotKey,Integration}.swift Tests/TypingFixture.swift -framework Carbon -o .build/typing-driver
    .build/typing-driver
fi
if [[ ${1:-} == --wechat ]]; then
    swiftc -swift-version 5 -parse-as-library Sources/{Models,HotKey,Integration}.swift Tests/WeChatFocus.swift -framework Carbon -o .build/wechat-focus
    .build/wechat-focus --switch
fi
if [[ ${1:-} == --settings ]]; then
    swiftc -swift-version 5 -g -parse-as-library -D PREVIEW Sources/*.swift Tests/SettingsChecks.swift -framework Carbon -o .build/settings-checks
    .build/settings-checks
fi
if [[ ${1:-} == --speech ]]; then
    say -v Samantha -r 150 -o .build/en.aiff "Today we are testing continuous dictation. The window should show the words while I am still speaking. We can switch between English and Chinese."
    say -v Tingting -r 155 -o .build/zh.aiff "你好，今天我们正在测试中文语音识别。说话的时候，屏幕上会显示文字。我们也可以切换不同的模型。"
    for l in en zh; do
        ffmpeg -loglevel error -y -i .build/$l.aiff -ac 1 -ar 16000 -f f32le .build/$l.raw
    done
    .build/checks --speech
fi
