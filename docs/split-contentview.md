# 任务：把 TidyAlbum/ContentView.swift 按页面拆成多个文件

## 背景

- 项目：iOS SwiftUI App「Minus」（相册整理），仓库根目录 `/Users/dai/Documents/GitHub/相册整理`，Xcode 工程 `minus.xcodeproj`，主 target `minus`，另有小组件 target `DailyBlindBoxWidgetExtension`。
- 最低系统 iOS 16，不要引入 iOS 17+ API。
- `TidyAlbum/ContentView.swift` 约 7900 行、68 个类型，几乎所有页面都在里面，多人并行修改时频繁冲突、编译慢。
- 目标：按页面拆成约 13 个文件，`ContentView.swift` 只留根视图、标签切换和弹窗调度（约 1400 行）。
- 已有先例：统计页已经拆到 `TidyAlbum/InsightsView.swift`，写法可参考。
- 回复和代码注释都用中文。

## 硬性规则

1. **只搬代码，不改逻辑。** 不改名、不重排版、不删注释、不顺手修 bug 或优化。类型上方的 `///` 注释跟着类型一起搬。
2. **唯一允许的代码修改**是去掉跨文件使用的类型前面的 `private` / `fileprivate`（见下文清单），以及每个新文件顶部的 `import`。类型内部的 `private` 属性、方法一律不动。
3. 新文件全部放在 `TidyAlbum/` 目录下，与 `InsightsView.swift` 同级，不建子目录。
4. 每搬完一个文件：编译 → 通过 → 单独 git 提交，再搬下一个。不要一次搬完再编译。
5. 某一步怎么都编译不过时，`git checkout` 回退这一步重来，不要边搬边修逻辑。
6. 仓库是私有的，提交时照常包含配置和密钥文件，不需要跳过或警告。

## 第 0 步：开始前

1. 运行 `git status`。如果有未提交的改动，**先停下来问用户**是否可以把当前状态整体提交为基线（提交信息：`Baseline before splitting ContentView`）。不要擅自丢弃或暂存别人的改动。
2. 确认拆分期间没有其他人或 AI 在改 `ContentView.swift`（问用户）。
3. 文件第 1 行目前是 `    import PhotosUI`（前面多了 4 个空格），在基线提交后顺手去掉空格。
4. 先完整编译一次，确认基线能编译通过：

```bash
cd /Users/dai/Documents/GitHub/相册整理
xcodebuild -project minus.xcodeproj -scheme minus \
  -destination 'generic/platform=iOS Simulator' \
  -configuration Debug build CODE_SIGNING_ALLOWED=NO 2>&1 \
  | grep -E "error:|BUILD (SUCCEEDED|FAILED)" | sort -u
```

## 拆分清单（按顺序执行，耦合低的先搬）

行号会随搬运变化，请按类型名定位（例如搜索 `^private struct SettingsView`）。一个类型的范围是从它的声明（含上方 `///` 注释）到下一个顶层声明之前。

| 顺序 | 新文件 | 搬入的顶层声明 | 约行数 |
|---|---|---|---|
| 1 | `PhotoModels.swift` | `PhotoItem`, `ArtworkKind`, `PhotoGroupKind`, `PhotoGroup` | 180 |
| 2 | `Theme.swift` | 文件末尾的 `extension Color`（`tidyBackground`、`tidyAccent` 等颜色） | 30 |
| 3 | `SharedViews.swift` | `TidyEmptyStateView`, `PrivacyFootnote`, `ArtworkView`, `PhotoThumbnail`, `SampleArtwork` | 270 |
| 4 | `SettingsView.swift` | `SettingsView` | 220 |
| 5 | `PendingView.swift` | `PendingView`, `PendingPhotoCell` | 135 |
| 6 | `TimeGroupsView.swift` | `TimeGranularity`, `TimeGroupsView`, `TimeBucketTile` | 350 |
| 7 | `PhotoSearchView.swift` | `PhotoSearchRequest`, `PhotoSearchView`, `PhotoSearchResultCell`, `PhotoSearchScopeSettingsView` | 615 |
| 8 | `PhotoListView.swift` | `PhotoDetailView`, `PhotoListView`, `DuplicateRecommendationBar`, `PhotoListCell`, `GroupReviewStart`, `PhotoListLimit` | 490 |
| 9 | `AlbumViews.swift` | `AlbumsView`, `AlbumMergeView`, `AlbumList`, `AlbumPickerView` | 630 |
| 10 | `HomeView.swift` | `HomeView`, `CardPressStyle`, `EntryRow`, `CategoryTile`, `CategoryDetailView`, `ResumeBanner`, `LibraryConnectionView`, `EmptyInboxView`, `GroupSection`, `GroupCard`, 顶层函数 `makeGroupSections(from:)` | 1300 |
| 11 | `OrganizeView.swift` | `OrganizeDecision`, `OrganizeQueueSource`, `OrganizeDeletionResult`, `OrganizeView`, `OrganizeSessionSummary`, `OrganizeDeletionReviewView`, `OrganizeSummaryView`, `PhotoCard` | 890 |
| 12 | `OrganizeSwipeView.swift` | `SwipeProgress`, `SwipeDragFeedback`, `OrganizeChromeBackground`, `SwipePressStyle`, `FullScreenSwipeView`, `GroupReviewView`, `OrganizeMediaPreview`, `ZoomableMediaPreview`, `FullScreenArtwork`, `FullScreenActionButton`, 以及 `private extension View`（只含 `mediaAspect(_:)`，只有这一块在用） | 1420 |
| 留下 | `ContentView.swift` | `ContentView`, `OrganizeQuotaPrompts`, `OrganizeAnalyticsSession`, `QuotaExceededPromptView`, `ToastMessage`, `AppSection`, `BottomBar`, `PhotoListSelection`, `ContentView_Previews` | 1400 |

如果搬运时发现清单里没有的顶层声明（其他人后来新增的），放进使用它的那个页面文件；被多个页面使用的放进 `SharedViews.swift`。

## 需要去掉 private 的类型

以下类型会跨文件使用，搬走后把 `private struct/enum/func` 改成 `struct/enum/func`：

- 被 `ContentView` 根视图使用：`HomeView`, `CardPressStyle`, `CategoryDetailView`, `GroupSection`, `makeGroupSections`, `AlbumsView`, `TimeGroupsView`, `TimeGranularity`, `PendingView`, `PhotoSearchView`, `PhotoDetailView`, `PhotoListView`, `SettingsView`, `OrganizeView`, `OrganizeDeletionResult`
- 页面之间互相使用：
  - `ToastMessage`：整理页
  - `AlbumPickerView`：整理页
  - `PendingPhotoCell`：整理页
  - `PhotoCard`：首页
  - `SwipeProgress`、`FullScreenSwipeView`：整理页
  - `GroupReviewView`：照片列表
  - `LibraryConnectionView`：时间页
  - `TidyEmptyStateView`：搜索页、照片列表
  - `PhotoThumbnail`：相簿页

这份清单是按名字搜索得出的，可能有遗漏或多余。**以编译器为准**：报 `cannot find 'X' in scope`，或者报 X 因为 `private` 而不可访问，就去掉 X 的 `private`；没报错的保持 `private`。

## 每个文件的操作步骤

1. 新建 `TidyAlbum/<文件名>.swift`，顶部按需写 import。原文件用到的是 `Photos`、`PhotosUI`、`StoreKit`、`SwiftUI`、`UIKit`，只保留这个文件实际用到的；不确定就全带上。
2. 从 `ContentView.swift` 原样剪切对应声明到新文件。
3. 把新文件注册进 `minus.xcodeproj/project.pbxproj`，**只加到 `minus` target**，不要加到小组件 target。需要改四处：
   - `PBXBuildFile` 段新增一行 `<BUILD_ID> /* X.swift in Sources */ = {isa = PBXBuildFile; fileRef = <FILE_ID> /* X.swift */; };`
   - `PBXFileReference` 段新增一行 `<FILE_ID> /* X.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = X.swift; sourceTree = "<group>"; };`
   - `TidyAlbum` 分组的 `children` 里加 `<FILE_ID> /* X.swift */,`（可参照 `InsightsView.swift` 所在的那一组）
   - `minus` target 的 `PBXSourcesBuildPhase` 的 `files` 里加 `<BUILD_ID> /* X.swift in Sources */,`

   ID 是 24 位大写十六进制。用之前先 `rg` 确认不重复：`A1000…` 和 `B1000…` 开头的 ID 已经用过，建议用 `C1000000000000000000XXXX` 系列。可以参照 `InsightsView.swift`（`B10000000000000000000001` / `B10000000000000000000002`）这几行的写法。
4. 编译（命令同第 0 步）。按报错去掉必要的 `private`，直到 `BUILD SUCCEEDED`。
5. 提交：`git add -A && git commit -m "Split <TypeName> out of ContentView"`。

## 验收标准

- 主 target 和小组件 target 都编译通过（上面的 scheme 编译会一起构建小组件）。
- `wc -l TidyAlbum/ContentView.swift` 在 1500 行以内。
- 对所有拆分提交执行 `git diff <基线提交>..HEAD --stat`：总新增行数和总删除行数应该大致相等，差额只来自 import、去掉的 `private`、pbxproj 的新增行。差额明显偏大说明改到了逻辑，要检查。
- 搜一遍确认没有重复定义：每个类型名在 `TidyAlbum/` 下只出现一次 `struct X` / `enum X` 的声明。
- 交付时告诉用户需要手动回归的流程：
  - 首页：轮播切换、进度卡、每月进度
  - 整理页：左右滑动、撤回、视频播放和静音、实况按钮、拍摄信息、分享、添加到相簿
  - 待删除页：确认删除
  - 时间页、相簿页（新建、删除、合并）、搜索、照片列表和详情、设置页、统计页

## 完成后回报

用中文简要说明：拆出了哪些文件（各多少行）、去掉了哪些类型的 `private`、提交了几个提交、有没有遇到清单外的声明以及放到了哪里。另外说明没做哪些事，比如没跑真机、需要用户手动回归。
