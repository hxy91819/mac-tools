#!/bin/bash
# 剪贴板清理器自动化验收脚本（Swift helper 版）
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INJECT="$ROOT/scripts/inject_clipboard.swift"
READ="$ROOT/scripts/read_clipboard.swift"
PASS=0; FAIL=0

ok()   { echo "  ✅ PASS: $1"; PASS=$((PASS+1)); }
fail() { echo "  ❌ FAIL: $1"; FAIL=$((FAIL+1)); }

# 读剪贴板字段
pb_field() { swift "$READ" 2>/dev/null | grep "^$1:" | cut -d' ' -f2-; }

# 注入
inject() { swift "$INJECT" "$1" "$2" >/dev/null 2>&1; }

# 动态发现 Debug 构建产物二进制路径（不硬编码 DerivedData hash）。
discover_binary() {
  local settings
  settings="$(xcodebuild -project "$ROOT/mac-tools/mac-tools.xcodeproj" \
    -scheme mac-tools -configuration Debug -showBuildSettings 2>/dev/null)"
  local bpd
  bpd="$(printf '%s\n' "$settings" | awk -F ' = ' '/BUILT_PRODUCTS_DIR/{print $2; exit}')"
  if [[ -n "$bpd" && -x "$bpd/mac-tools.app/Contents/MacOS/mac-tools" ]]; then
    printf '%s\n' "$bpd/mac-tools.app/Contents/MacOS/mac-tools"
    return 0
  fi
  return 1
}

echo "=== 启动 App ==="
pkill -x mac-tools 2>/dev/null; sleep 1
# 清理上次运行残留的 UserDefaults，确保 autoCleanEnabled 默认 true。
defaults delete com.mason.mac-tools autoCleanEnabled 2>/dev/null
rm -f "$TMPDIR/mac-tools-debug.log"
# 直接跑二进制：`open` 对 ad-hoc 签名的 LSUIElement app 可能因 LaunchServices 缓存启动失败。
BIN="$(discover_binary)" || { echo "ERROR: 找不到 Debug 构建产物，请先 xcodebuild build" >&2; exit 1; }
"$BIN" >/dev/null 2>&1 &
APP_PID=$!
sleep 2
ps -p $APP_PID >/dev/null && echo "App running (pid=$APP_PID)" || { echo "App did not start"; exit 1; }

echo ""
echo "=== 测试 1: RTF 富文本 → 纯文本 ==="
inject rtf "BoldRedHello"
sleep 1
echo "  注入后: $(pb_field TYPES) | HASRTF=$(pb_field HASRTF)"
sleep 2  # 等 App 1s 轮询清理
echo "  清理后: $(pb_field TYPES) | HASRTF=$(pb_field HASRTF)"
echo "  内容: \"$(pb_field STRING)\""
if [[ "$(pb_field HASRTF)" == "no" ]]; then ok "RTF 类型已清除"; else fail "RTF 类型仍存在"; fi
if [[ "$(pb_field STRING)" == *"BoldRedHello"* ]]; then ok "纯文本内容保留"; else fail "内容异常: \"$(pb_field STRING)\""; fi

echo ""
echo "=== 测试 2: HTML 富文本 → 纯文本 ==="
inject html "<b>Bold</b> <i>italic</i> text"
sleep 1
sleep 2
echo "  清理后: $(pb_field TYPES) | HASHTML=$(pb_field HASHTML)"
echo "  内容: \"$(pb_field STRING)\""
if [[ "$(pb_field HASHTML)" == "no" ]]; then ok "HTML 类型已清除"; else fail "HTML 类型仍存在"; fi
if [[ "$(pb_field STRING)" == *"Bold"* && "$(pb_field STRING)" == *"italic"* ]]; then ok "HTML 文本内容保留"; else fail "HTML 内容异常: \"$(pb_field STRING)\""; fi

echo ""
echo "=== 测试 3: 已是纯文本 → 跳过 ==="
inject plain "plainonly"
sleep 1
CC1=$(swift "$READ" 2>/dev/null | grep "^CHANGE:" || true)
sleep 2
echo "  清理后: $(pb_field TYPES)"
echo "  内容: \"$(pb_field STRING)\""
if [[ "$(pb_field STRING)" == "plainonly" ]]; then ok "纯文本内容未变"; else fail "纯文本被修改"; fi
if [[ "$(pb_field HASRTF)" == "no" && "$(pb_field HASHTML)" == "no" ]]; then ok "无富文本类型"; else fail "意外出现富文本"; fi

echo ""
echo "=== 测试 4: App 退出后不清理 ==="
kill $APP_PID 2>/dev/null; sleep 1
inject rtf "ShouldStayRich"
sleep 2
echo "  (App 退出) HASRTF=$(pb_field HASRTF)"
if [[ "$(pb_field HASRTF)" == "yes" ]]; then ok "App 退出后富文本保留"; else fail "App 退出后富文本被清理（异常）"; fi

echo ""
echo "=== 清理 ==="
pkill -x mac-tools 2>/dev/null
swift "$READ" >/dev/null 2>&1
# 清理测试期间可能写入的 UserDefaults 状态，避免污染下次运行。
defaults delete com.mason.mac-tools autoCleanEnabled 2>/dev/null

echo "============================="
echo "结果: $PASS passed, $FAIL failed"
echo "============================="
exit $FAIL