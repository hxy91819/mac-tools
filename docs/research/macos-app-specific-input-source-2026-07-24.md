# macOS 按前景 App 自动选择输入法或中文模式

**Date:** 2026-07-24
**Author:** Mason
**Research Type:** 技术调研

## Technical Research Scope Confirmation

**Research Topic:** macOS 按前景 App 自動選擇輸入法或中文模式
**Research Goals:** 優先尋找無需自行開發的可靠方案，並評估 Discord 優先使用繁體中文及微信輸入法相容性

**Technical Research Scope:**

- Architecture Analysis - design patterns, frameworks, system architecture
- Implementation Approaches - development methodologies, coding patterns
- Technology Stack - languages, frameworks, tools, platforms
- Integration Patterns - APIs, protocols, interoperability
- Performance Considerations - scalability, optimization, patterns

**Research Methodology:**

- Current web data with rigorous source verification
- Multi-source validation for critical technical claims
- Confidence level framework for uncertain information
- Comprehensive technical coverage with architecture-specific insights

**Scope Confirmed:** 2026-07-24

## Technology Stack Analysis

### Programming Languages

此問題不需要資料庫或雲端服務，核心是 macOS 本機輸入來源與前景應用事件。現成原生工具 Input Source Pro 使用 macOS 原生應用技術並以 GPLv3 開源；若自行整合到 mac-tools，最一致的語言仍是 Swift，必要時透過 Carbon Text Input Source Services（TIS）呼叫輸入來源 API。若採通用自動化工具，Hammerspoon 使用少量 Lua 配置。

_Popular Languages: Swift／Objective-C（原生 macOS）、Lua（Hammerspoon 自動化）_
_Performance Characteristics: 全部屬事件驅動、本機常駐的小型工作，無需輪詢網路或引入後端_
_Sources: https://github.com/runjuu/InputSourcePro ; https://www.hammerspoon.org/docs/hs.keycodes.html_

### Development Frameworks and Libraries

首選現成方案 Input Source Pro 已封裝「按目前 App／網站切換輸入來源」；Hammerspoon 則提供 `hs.application.watcher` 監聽前景 App，以及 `hs.keycodes.currentSourceID`／`setMethod` 切換 macOS 輸入來源。若需要發送微信輸入法內部的 `Shift+Option+F`，Keyboard Maestro 可用 Application Trigger 配合 Type a Keystroke，毋須寫程式，但快捷鍵是 toggle，存在狀態漂移風險。

_Major Frameworks: Input Source Pro、Hammerspoon、Keyboard Maestro_
_Ecosystem Maturity: Input Source Pro 2.11.0 於 2026-06-21 發布且倉庫未封存；Hammerspoon 與 Keyboard Maestro 均有公開文件_
_Sources: https://inputsource.pro/ ; https://github.com/runjuu/InputSourcePro ; https://www.hammerspoon.org/docs/hs.keycodes.html ; https://wiki.keyboardmaestro.com/trigger/Application ; https://wiki.keyboardmaestro.com/action/Type_a_Keystroke_

### Database and Storage Technologies

不需要資料庫。按 App 的規則只需儲存 bundle identifier 到 input-source identifier 的小型映射；現成工具自行管理偏好設定。mac-tools 若未來自建，可繼續使用 UserDefaults，符合目前「除布林偏好外不做執行期磁碟寫入」的專案約束，但若增加字串映射，需先確認是否接受擴展該約束。

_Relational Databases: 不適用_
_NoSQL Databases: 不適用_
_In-Memory Databases: 不適用_
_Data Warehousing: 不適用_

### Development Tools and Platforms

Input Source Pro 支援 macOS 11+，可由 Homebrew Cask 或 DMG 安裝，最貼近「不用開發」。macOS 原生的「自動切換到文稿的輸入法」只承諾按文稿記憶至文稿關閉，並非按 App 規則；Discord／Electron 是否可借此工作需實機測試。Discord 的介面語言與拼寫檢查不會控制輸入來源。

_Build Systems: 現成工具無需建置；自建則沿用 Xcode/xcodebuild_
_Testing: 應以 Discord 啟用、切出、重啟及手動改變微信簡繁狀態的狀態矩陣實測_
_Sources: https://support.apple.com/guide/mac-help/change-input-sources-settings-mchl84525d76/mac ; https://support.discord.com/hc/en-us/articles/360000877191-Spellcheck-in-Discord ; https://support.discord.com/hc/en-us/articles/216406447-How-can-I-change-Discord-s-Language_

### Cloud Infrastructure and Deployment

此功能完全本機運作，不需要 AWS、Azure、GCP、容器、Serverless、CDN 或網路帳號。這也是優先選擇 Input Source Pro 或系統原生功能的原因：低延遲、低資源占用，且無需傳輸輸入內容。

_Major Cloud Providers: 不適用_
_Container Technologies: 不適用_
_Serverless Platforms: 不適用_
_CDN and Edge Computing: 不適用_

### Technology Adoption Trends

目前較成熟的做法不是模擬快捷鍵，而是將「繁體中文」設為可被 macOS 辨識的獨立 Input Source，再用前景 App 規則選取它。Input Source Pro 對 per-app／per-website 的支援正是此模式。微信輸入法的 `Shift+Option+F` 則較像同一輸入法內部的簡繁切換狀態；在沒有公開、可設定為明確目標狀態的 API 前，任何「進 Discord 就按一次」方案都可能因漏事件或初始狀態不同而反向切換。

本機已安裝的微信輸入法 2.2.1（build 634）只向 TIS 註冊一個可見拼音模式 `com.tencent.inputmethod.wetype.pinyin`，但內部設定與二進位同時包含 `traditionalShortcut`、`SimplifiedToTraditional` 及簡／繁切換 action。這強烈證實簡繁是微信內部狀態，而不是兩個可由一般輸入來源工具分別選定的 macOS Input Source。其 Info.plist 未提供簡繁控制 URL Scheme，亦未找到公開 CLI 或 AppleScript 介面。

_Migration Pattern: 從全域熱鍵／toggle 模擬，轉向 bundle identifier → 明確 input source identifier 的確定性映射_
_Emerging Technologies: 無；重點是使用成熟的 macOS TIS 與應用啟用事件_
_Community Trends: 免費開源、可由 Homebrew 安裝的 Input Source Pro 是目前與需求最吻合且維護活躍的選項_
_Sources: https://inputsource.pro/ ; https://github.com/runjuu/InputSourcePro ; https://support.apple.com/guide/mac-help/change-input-sources-settings-mchl84525d76/mac ; https://type.weixin.qq.com/_
