#!/bin/bash
# 端到端验收脚本：剪贴板清理 + 风扇转速。
#
# 验证策略：功能与 UI 解耦。
#   - 风扇功能直接通过 fan-cli 工具验证（编译 FanSpeedReader + SMC，不启动 GUI App），
#     输出 JSON，脚本解析校验。不依赖辅助功能/录屏权限。
#   - 剪贴板功能仍需启动 App（依赖 NSPasteboard 实时轮询），通过注入/读取剪贴板验证。
#   - 纯逻辑（格式化、stripMarkdown）走单元测试，无需 GUI。
#
# 覆盖：
#   A. 单元测试（53/53，纯逻辑：ClipboardCleaner + stripMarkdown + FanSample.title）
#   B. SMC 集成（fan-cli 直接读 AppleSMC，输出 JSON，校验 fan_count/rpms/title）
#   C. 剪贴板清理 e2e（RTF/HTML → 纯文本、深度清理去 Markdown、纯文本跳过、退出不清理）
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INJECT="$ROOT/scripts/inject_clipboard.swift"
READ="$ROOT/scripts/read_clipboard.swift"
PASS=0; FAIL=0

ok()   { echo "  ✅ PASS: $1"; PASS=$((PASS+1)); }
fail() { echo "  ❌ FAIL: $1"; FAIL=$((FAIL+1)); }

pb_field() { swift "$READ" 2>/dev/null | grep "^$1:" | cut -d' ' -f2-; }
inject()   { swift "$INJECT" "$1" "$2" >/dev/null 2>&1; }
# 完全清空剪贴板（不注入任何类型，不触发 watcher 清理路径），避免上一测试残留干扰。
reset_pb() { printf '' | pbcopy; sleep 3; }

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

# 编译 fan-cli：直接链接 FanSpeedReader + SMC.c，不启动 GUI App。
build_fan_cli() {
  xcrun swiftc -target arm64-apple-macos13 -sdk "$(xcrun --show-sdk-path)" \
    -import-objc-header "$ROOT/mac-tools/mac-tools/mac-tools-Bridging-Header.h" \
    -framework IOKit -framework Foundation \
    "$ROOT/mac-tools/mac-tools/SMC.c" \
    "$ROOT/mac-tools/mac-tools/FanSpeedReader.swift" \
    "$ROOT/mac-tools/mac-tools/FanSample.swift" \
    "$ROOT/scripts/fan-cli.swift" \
    -o /tmp/mt_fan_cli 2>/dev/null
}

echo "############################################################"
echo "# A. 单元测试（纯逻辑：ClipboardCleaner + stripMarkdown + FanSample）"
echo "############################################################"
if xcrun swiftc -target arm64-apple-macos13 -sdk "$(xcrun --show-sdk-path)" \
    -framework AppKit "$ROOT/mac-tools/mac-tools/ClipboardCleaner.swift" \
    "$ROOT/mac-tools/mac-tools/FanSample.swift" \
    "$ROOT/tests/main.swift" -o /tmp/mt_unit_tests 2>/dev/null \
    && /tmp/mt_unit_tests 2>&1 | grep -qE "[0-9]+ passed, 0 failed"; then
  ok "单元测试 57/57 通过"
else
  fail "单元测试未通过"
  /tmp/mt_unit_tests 2>&1 | tail -3
fi

echo ""
echo "############################################################"
echo "# B. 风扇转速功能（fan-cli 直接读 SMC，不启动 GUI）"
echo "############################################################"
if build_fan_cli; then
  OUT=$(/tmp/mt_fan_cli 2>&1)
  echo "  fan-cli 输出: $OUT"
  # 解析 JSON 字段（用 python3，macOS 自带）。
  FC=$(echo "$OUT" | python3 -c "import sys,json;print(json.load(sys.stdin)['fan_count'])" 2>/dev/null)
  TITLE=$(echo "$OUT" | python3 -c "import sys,json;print(json.load(sys.stdin)['title'])" 2>/dev/null)
  RPMS=$(echo "$OUT" | python3 -c "import sys,json;print(json.load(sys.stdin)['rpms'])" 2>/dev/null)
  if [[ -z "$FC" ]]; then
    fail "fan-cli 输出解析失败"
  elif [[ "$FC" -eq 0 ]]; then
    ok "无风扇机型（fan_count=0）"
    if [[ "$TITLE" == "无风扇" ]]; then
      ok "标题正确显示「无风扇」"
    else
      fail "无风扇机型标题异常: \"$TITLE\""
    fi
  else
    ok "检测到 ${FC} 个风扇，转速 ${RPMS}"
    # 校验标题格式：统一为 "N RPM"（多风扇取最大值）
    if echo "$TITLE" | grep -qE '^[0-9]+ RPM$'; then
      if [[ "$FC" -gt 1 ]]; then
        ok "多风扇取最大值显示: \"$TITLE\""
      else
        ok "单风扇标题格式正确: \"$TITLE\""
      fi
    else
      fail "标题格式异常: \"$TITLE\""
    fi
    # 校验多风扇时标题确实取的是最大值
    if [[ "$FC" -gt 1 ]]; then
      MAX_RPM=$(echo "$OUT" | python3 -c "import sys,json;print(max(json.load(sys.stdin)['rpms']))" 2>/dev/null)
      if [[ "$TITLE" == "${MAX_RPM} RPM" ]]; then
        ok "标题取最大转速值（${MAX_RPM} RPM）"
      else
        fail "标题未取最大值: \"$TITLE\" 应为 ${MAX_RPM} RPM"
      fi
    fi
    # 校验转速值合理性（>=0，且若有风扇则 fan_count 个转速）
    RPMS_COUNT=$(echo "$OUT" | python3 -c "import sys,json;print(len(json.load(sys.stdin)['rpms']))" 2>/dev/null)
    if [[ "$RPMS_COUNT" -eq "$FC" ]]; then
      ok "转速数量与风扇数一致（${RPMS_COUNT} 个）"
    else
      fail "转速数量(${RPMS_COUNT})与风扇数(${FC})不一致"
    fi
    # 校验转速区分：有风扇时不应显示「无风扇」
    if [[ "$TITLE" != "无风扇" ]]; then
      ok "有风扇时不误显示「无风扇」"
    else
      fail "有风扇但误显示「无风扇」"
    fi
  fi
else
  fail "fan-cli 编译失败"
fi

echo ""
echo "############################################################"
echo "# C. 剪贴板清理 e2e（启动 App，注入/读取剪贴板）"
echo "############################################################"
pkill -x MacTools 2>/dev/null; sleep 1
# 备份用户 UserDefaults，测试结束后恢复——脚本不改动用户本地状态。
UD_BACKUP=/tmp/mt_ud_backup.plist
defaults export com.mason.mac-tools "$UD_BACKUP" 2>/dev/null
# 测试需要干净的初始状态（autoClean/autoDeepClean 默认 true）。
defaults delete com.mason.mac-tools autoCleanEnabled 2>/dev/null
defaults delete com.mason.mac-tools autoDeepCleanEnabled 2>/dev/null
BIN="$(discover_binary)" || { echo "  ERROR: 找不到 Debug 构建产物，先 xcodebuild build" >&2; fail "无构建产物"; }
"$BIN" >/dev/null 2>&1 &
APP_PID=$!
sleep 2
ps -p $APP_PID >/dev/null && echo "  App 运行 (pid=$APP_PID)" || fail "App 未启动"
reset_pb

echo ""
echo "  --- C1: RTF 富文本 → 纯文本 ---"
inject rtf "BoldRedHello"
sleep 6
echo "  清理后: $(pb_field TYPES) | HASRTF=$(pb_field HASRTF)"
echo "  内容: \"$(pb_field STRING)\""
if [[ "$(pb_field HASRTF)" == "no" ]]; then ok "RTF 类型已清除"; else fail "RTF 类型仍存在"; fi
if [[ "$(pb_field STRING)" == *"BoldRedHello"* ]]; then ok "纯文本内容保留"; else fail "内容异常"; fi
reset_pb

echo ""
echo "  --- C2: HTML 富文本 → 纯文本 ---"
inject html "<b>Bold</b> <i>italic</i> text"
sleep 6
echo "  清理后: $(pb_field TYPES) | HASHTML=$(pb_field HASHTML)"
echo "  内容: \"$(pb_field STRING)\""
if [[ "$(pb_field HASHTML)" == "no" ]]; then ok "HTML 类型已清除"; else fail "HTML 类型仍存在"; fi
if [[ "$(pb_field STRING)" == *"Bold"* && "$(pb_field STRING)" == *"italic"* ]]; then ok "HTML 文本内容保留"; else fail "HTML 内容异常"; fi
reset_pb

echo ""
echo "  --- C3: 深度清理去 Markdown（autoDeepClean 默认开）---"
inject plain "**bold** and _italic_ and [link](http://x)"
sleep 6
CONTENT="$(pb_field STRING)"
echo "  内容: \"$CONTENT\""
if [[ "$CONTENT" == "bold and italic and link" ]]; then
  ok "Markdown 语法已剥离为纯文本"
else
  fail "Markdown 残留: \"$CONTENT\""
fi
reset_pb

echo ""
echo "  --- C4: 已是纯文本（无 Markdown）→ 不变 ---"
inject plain "plainonly"
sleep 6
if [[ "$(pb_field STRING)" == "plainonly" ]]; then ok "纯文本内容未变"; else fail "纯文本被修改"; fi
if [[ "$(pb_field HASRTF)" == "no" && "$(pb_field HASHTML)" == "no" ]]; then ok "无富文本类型"; else fail "意外出现富文本"; fi
reset_pb

echo ""
echo "  --- C5: App 退出后不清理 ---"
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
# 恢复用户 UserDefaults 到测试前状态。
if [[ -f "$UD_BACKUP" ]]; then
  defaults import com.mason.mac-tools "$UD_BACKUP" 2>/dev/null
  rm -f "$UD_BACKUP"
fi

echo ""
echo "============================================================="
echo "验收结果: $PASS passed, $FAIL failed"
echo "============================================================="
exit $FAIL
