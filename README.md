# 锻炼合并助手 · WorkoutMerge

锻炼合并助手通过 Apple HealthKit 将多条骑行或步行记录合并为一条新记录。可先预览合并结果，再确认保存。原始锻炼保留。

当前版本为 **0.4.6 build 32**，需要 **iOS 17 或更新版本**。

## 功能

- 选择一段日期内的骑行或步行记录，任选两条以上合并。
- 两种时间模式：「保留真实时间」沿用原记录的时间轴，「连续拼接」把后段前移并生成对应的测量副本。
- 保存前预览合并后的距离、热量、路线、心率与天气信息。
- 保存后在 Apple 健身核对，可在「撤回」页删掉由本应用写入的记录。

## 使用

1. 在「合并」页授权读取，加载并选择要合并的原始锻炼。
2. 选择保留真实时间或连续拼接，预览路线和统计。
3. 到「保存」页授权写入，确认保存合并记录，然后在 Apple 健身核对。
4. 如需撤回，在「撤回」页选中由本应用生成的记录并确认。

应用读取所选锻炼及相关测量，用于预览、保存和核对。项目没有将锻炼记录上传至服务器的功能，详细的数据范围见 [隐私说明](PRIVACY.md)。

## 构建与测试

在装有 Xcode（16 或更新版本）和 Python 3 的 Mac 上，从仓库根目录运行以下命令。

```sh
swift test
python3 generate_project.py
open build/WorkoutMerge.xcodeproj
```

`swift test` 只覆盖 `Core` 里的合并计算规则；`generate_project.py` 会生成 `build/WorkoutMerge.xcodeproj` 和 App 图标。真机运行时，在 Xcode 中选择 `WorkoutMerge` Scheme 和目标 iPhone，配置具备 HealthKit 能力的开发签名。按签名团队的要求设置 Bundle ID。

代码结构：

- `App/`：SwiftUI 界面、HealthKit 读写与预览逻辑，由生成器工程编译进 App。
- `Core/`：与 HealthKit 无关的纯计算规则（合并计划、路线、心率、热量、环境数据）。
- `Tests/`：`Core` 的 XCTest 规则测试，`swift test` 运行。
- `UITests/`：冷启动界面测试，需在模拟器上运行。

## 分发与安装

手动打包工作流产出的 IPA 包含临时签名和可替换的 HealthKit 能力模板，安装到 iPhone 前需要使用自己的开发签名重新签名。需要用自己的 Apple ID 在 Xcode 里签名，或用侧载工具按自己的证书重新签名后安装。免费开发者账号也支持 HealthKit 能力，但 Personal Team 的描述文件 7 天后失效，需要重新签名。本仓库不提供已签名的安装包。

**先定 Bundle ID，再写健康数据。** 记录的归属判定使用应用的 Bundle ID；如果写完记录后又改 Bundle ID，新安装的 App 在「撤回」页将无法列出旧记录（健康 App 中的数据仍在，可在健康 App 中手动删除）。

## 工作流

- **Swift tests and unsigned build**：push 到 `main` 或提交 PR 时自动运行 `swift test`、生成工程并做无签名编译，不产出安装包。
- **Build workout merge app**：手动触发，构建并打包供本地签名的 IPA（未签名，保留 1 天）。该工作流会启动完整的 macOS 构建与打包，耗时数分钟，触发前需勾选确认。
- **Cold-start UI check**：手动触发，在模拟器上运行冷启动界面测试并导出截图。

## 已知限制

build 32 已在 iPhone 上验证一组长骑行和一组短骑行的合并。两组均核对了距离、动态千卡和路线，Apple 健身中均显示温湿度和训练后心率。

- 长骑行合并后的「单段」粒度与原生记录有差异，短骑行合并后仍可能缺少「单段」表。
- 合并记录的 AQI 未显示，来源图标仍为占位。
- 心率区间时长和总千卡尚未完成验收。
- 心率分区边界来自 iOS 27 的体能训练分区配置；系统不提供时，心率曲线按兜底色绘制，区间时长不能作为准确值参考。

## 许可

以 MIT 许可证发布，详见 [LICENSE](LICENSE)。本项目与 Apple 无隶属关系；使用前请自行备份或在可恢复的记录上测试。
