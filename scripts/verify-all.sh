#!/bin/bash
# 端到端验收脚本：剪贴板清理 + 风扇转速。
#
# 覆盖：
#   A. 单元测试（48/48，纯逻辑）
#   B. SMC 二进制集成（证明 AppleSMC 连接可打开、读到风扇值或正确判为无风扇）
#   C. 风扇转速 e2e（启动 App → 读 stdout FAN_TITLE → 校验菜单栏标题格式）
#   D. 剪贴板清理 e2e（RTF/HTML → 纯文本、深度清理去 Markdown、纯文本跳过、退出不清理）
#
# 依赖：GUI 会话（剪贴板与菜单栏需要）、Xcode 命令行工具、stdbuf（macOS 自带）。
# 不依赖：辅助功能/录屏权限（通过 mtTestEmit stdout 钩子读取菜单栏标题）。
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INJECT="$ROOT/scripts/inject_clipboard.swift"
READ="$ROOT/scripts/read_clipboard.swift"
PASS=0; FAIL=0

ok()   { echo "  ✅ PASS: $1"; PASS=$((PASS+1)); }
fail() { echo "  ❌ FAIL: $1"; FAIL=$((FAIL+1)); }

pb_field() { swift "$READ" 2>/dev/null | grep "^$1:" | cut -d' ' -f2-; }
inject()   { swift "$INJECT" "$1" "$2" >/dev/null 2>&1; }
# 重置剪贴板为纯文本，避免上一个测试残留干扰自循环基线。
reset_pb() { swift "$INJECT" plain "reset" >/dev/null 2>&1; sleep 2; }

# 发现 Debug 构建产物路径（不硬编码 DerivedData hash）。
discover_binary() {
  local settings bpd
  settings="$(xcodebuild -project "$ROOT/mac-tools/mac-tools.xcodeproj" \
    -scheme mac-tools -configuration Debug -showBuildSettings 2>/dev/null)"
  bpd="$(printf '%s\n' "$settings" | awk -F ' = ' '/BUILT_PRODUCTS_DIR/{print $2; exit}')"
  if [[ -n "$bpd" && -x "$bpd/MacTools.app/Contents/MacOS/MacTools" ]]; then
    printf '%s\n' "$bpd/MacTools.app/Contents/MacOS/MacTools"
    return 0
  fi
  return 1
}

echo "############################################################"
echo "# A. 单元测试（纯逻辑：ClipboardCleaner + stripMarkdown）"
echo "############################################################"
if xcrun swiftc -target arm64-apple-macos13 -sdk "$(xcrun --show-sdk-path)" \
    -framework AppKit "$ROOT/mac-tools/mac-tools/ClipboardCleaner.swift" \
    "$ROOT/tests/main.swift" -o /tmp/mt_unit_tests 2>/dev/null \
    && /tmp/mt_unit_tests 2>&1 | grep -q "48 passed, 0 failed"; then
  ok "单元测试 48/48 通过"
else
  fail "单元测试未通过"
  /tmp/mt_unit_tests 2>&1 | tail -3
fi

echo ""
echo "############################################################"
echo "# B. SMC 二进制集成（证明 AppleSMC 读取链路在本机工作）"
echo "############################################################"
PROBE=/tmp/mt_fan_probe
cat > /tmp/mt_fan_probe.c <<'C'
#include "SMC.h"
#include <stdio.h>
#include <string.h>
int main(void){
  io_connect_t c = SMCOpen();
  if(!c){ printf("SMCOpen failed\n"); return 1; }
  // 风扇数量（FNum，ui8 类型）
  int fnum = SMCGetUInt8Value(c,"FNum");
  printf("FNum=%d\n", fnum);
  // 逐个读 F0Ac/F1Ac，报告键是否存在 + 转速
  for(int i=0;i<=1;i++){
    char key[5]; snprintf(key,5,"F%dAc",i);
    SMCKeyData_t v;
    kern_return_t r = SMCReadKey(c,key,&v);
    double rpm = SMCGetFloatValue(c,key);
    printf("%s: ret=%d rpm=%.1f\n", key, r, rpm);
  }
  SMCClose(c);
  return 0;
}
C
if xcrun cc -target arm64-apple-macos13 -isysroot "$(xcrun --show-sdk-path)" \
    -I"$ROOT/mac-tools/mac-tools" -framework IOKit \
    /tmp/mt_fan_probe.c "$ROOT/mac-tools/mac-tools/SMC.c" -o "$PROBE" 2>/dev/null; then
  OUT=$("$PROBE" 2>&1)
  echo "  SMC 原始读值:"
  echo "$OUT" | sed 's/^/    /'
  FNUM=$(echo "$OUT" | grep '^FNum=' | cut -d= -f2)
  F0RET=$(echo "$OUT" | grep '^F0Ac:' | sed 's/.*ret=\([0-9]*\).*/\1/')
  if echo "$OUT" | grep -q '^SMCOpen failed'; then
    fail "AppleSMC 连接失败"
  elif [[ -n "$FNUM" && "$FNUM" -gt 0 ]] 2>/dev/null; then
    ok "FNum=${FNUM}，检测到 ${FNUM} 个风扇"
    # 验证风扇键存在且可读（转速可为 0）
    if [[ "$F0RET" == "0" ]]; then
      ok "F0Ac 键存在（ret=0），转速区分逻辑可正确工作"
    else
      fail "F0Ac 键读取失败（ret=$F0RET）"
    fi
  elif [[ "$F0RET" == "0" ]]; then
    ok "FNum 读不到但 F0Ac 存在，回退探测路径正常"
  else
    ok "无风扇机型（F0Ac 键不存在），将显示「无风扇」"
  fi
else
  fail "SMC 探针编译失败"
fi

echo ""
echo "############################################################"
echo "# C. 风扇转速 e2e（App → 菜单栏标题）"
echo "############################################################"
pkill -x MacTools 2>/dev/null; sleep 1
BIN="$(discover_binary)" || { echo "  ERROR: 找不到 Debug 构建产物，先 xcodebuild build" >&2; fail "无构建产物"; }
# 开启测试输出钩子，5 秒采样一次。stdbuf 关闭 stdout 缓冲（GUI app 默认块缓冲）。
defaults write com.mason.mac-tools mtTestEmit -bool true
rm -f /tmp/mt_fan_e2e.log
stdbuf -oL -eL "$BIN" >/tmp/mt_fan_e2e.log 2>&1 &
APP_PID=$!
sleep 7   # 等待至少一次 5s 采样
if ps -p $APP_PID >/dev/null 2>&1; then
  ok "App 启动并持续运行 (pid=$APP_PID)"
else
  fail "App 启动后退出"
fi
TITLE=$(grep -m1 '^FAN_TITLE:' /tmp/mt_fan_e2e.log | sed 's/^FAN_TITLE: //')
SAMPLE=$(grep -m1 '^FAN_SAMPLE:' /tmp/mt_fan_e2e.log | sed 's/^FAN_SAMPLE: //')
echo "  FAN_SAMPLE: $SAMPLE"
echo "  FAN_TITLE : \"$TITLE\""
if [[ -z "$TITLE" ]]; then
  fail "未捕获到菜单栏风扇标题"
else
  if [[ "$TITLE" == "无风扇" ]]; then
    ok "无风扇机型正确显示「无风扇」"
  elif echo "$TITLE" | grep -qE '^[0-9]+ RPM$'; then
    ok "单风扇标题格式正确: \"$TITLE\""
    if [[ "$TITLE" == "0 RPM" ]]; then
      ok "风扇停转（转速 0）正确显示「0 RPM」而非「无风扇」"
    fi
  elif echo "$TITLE" | grep -qE '^1: [0-9]+  2: [0-9]+ RPM$'; then
    ok "多风扇标题格式正确: \"$TITLE\""
  else
    fail "风扇标题格式异常: \"$TITLE\""
  fi
fi
kill $APP_PID 2>/dev/null; sleep 1
defaults delete com.mason.mac-tools mtTestEmit 2>/dev/null

echo ""
echo "############################################################"
echo "# D. 剪贴板清理 e2e"
echo "############################################################"
pkill -x MacTools 2>/dev/null; sleep 1
defaults delete com.mason.mac-tools autoCleanEnabled 2>/dev/null
defaults delete com.mason.mac-tools autoDeepCleanEnabled 2>/dev/null
BIN="$(discover_binary)" || { fail "无构建产物"; }
"$BIN" >/dev/null 2>&1 &
APP_PID=$!
sleep 2
ps -p $APP_PID >/dev/null && echo "  App 运行 (pid=$APP_PID)" || fail "App 未启动"
# 预热一次：让 watcher 建立基线。
reset_pb

echo ""
echo "  --- D1: RTF 富文本 → 纯文本 ---"
inject rtf "BoldRedHello"
sleep 3
echo "  清理后: $(pb_field TYPES) | HASRTF=$(pb_field HASRTF)"
echo "  内容: \"$(pb_field STRING)\""
if [[ "$(pb_field HASRTF)" == "no" ]]; then ok "RTF 类型已清除"; else fail "RTF 类型仍存在"; fi
if [[ "$(pb_field STRING)" == *"BoldRedHello"* ]]; then ok "纯文本内容保留"; else fail "内容异常"; fi
reset_pb

echo ""
echo "  --- D2: HTML 富文本 → 纯文本 ---"
inject html "<b>Bold</b> <i>italic</i> text"
sleep 3
echo "  清理后: $(pb_field TYPES) | HASHTML=$(pb_field HASHTML)"
echo "  内容: \"$(pb_field STRING)\""
if [[ "$(pb_field HASHTML)" == "no" ]]; then ok "HTML 类型已清除"; else fail "HTML 类型仍存在"; fi
if [[ "$(pb_field STRING)" == *"Bold"* && "$(pb_field STRING)" == *"italic"* ]]; then ok "HTML 文本内容保留"; else fail "HTML 内容异常"; fi
reset_pb

echo ""
echo "  --- D3: 深度清理去 Markdown（autoDeepClean 默认开）---"
inject plain "**bold** and _italic_ and [link](http://x)"
sleep 3
CONTENT="$(pb_field STRING)"
echo "  内容: \"$CONTENT\""
if [[ "$CONTENT" == "bold and italic and link" ]]; then
  ok "Markdown 语法已剥离为纯文本"
else
  fail "Markdown 残留: \"$CONTENT\""
fi
reset_pb

echo ""
echo "  --- D4: 已是纯文本（无 Markdown）→ 不变 ---"
inject plain "plainonly"
sleep 3
if [[ "$(pb_field STRING)" == "plainonly" ]]; then ok "纯文本内容未变"; else fail "纯文本被修改"; fi
if [[ "$(pb_field HASRTF)" == "no" && "$(pb_field HASHTML)" == "no" ]]; then ok "无富文本类型"; else fail "意外出现富文本"; fi
reset_pb

echo ""
echo "  --- D5: App 退出后不清理 ---"
kill $APP_PID 2>/dev/null; sleep 1
inject rtf "ShouldStayRich"
sleep 2
echo "  (App 退出) HASRTF=$(pb_field HASRTF)"
if [[ "$(pb_field HASRTF)" == "yes" ]]; then ok "App 退出后富文本保留"; else fail "App 退出后富文本被清理"; fi

echo ""
echo "############################################################"
echo "# 清理"
echo "############################################################"
pkill -x MacTools 2>/dev/null
swift "$READ" >/dev/null 2>&1
defaults delete com.mason.mac-tools autoCleanEnabled 2>/dev/null
defaults delete com.mason.mac-tools autoDeepCleanEnabled 2>/dev/null
defaults delete com.mason.mac-tools mtTestEmit 2>/dev/null

echo ""
echo "============================================================="
echo "验收结果: $PASS passed, $FAIL failed"
echo "============================================================="
exit $FAIL