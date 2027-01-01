#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]; then
    export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
args=()
if [ -d "$frameworks/Testing.framework" ]; then
    args=(-Xswiftc -F -Xswiftc "$frameworks" -Xlinker -F -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$frameworks")
fi
swift test -c release -j 2 --build-system native -Xswiftc -module-cache-path -Xswiftc "$PWD/.build/TestingModuleCache" "${args[@]}" --filter 'EconomyClientTests|EconomyUsageTests|LocalCommandsTests|UsageTests|LiveClientTests|LiveTests|KeysTests|KeyNameTests|TakeoverTests|HaltTests|BrowserBridgeTests|FunctionShortcutsTests'
