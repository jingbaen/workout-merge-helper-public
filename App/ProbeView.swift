import SwiftUI
import HealthKit

@MainActor struct ProbeView: View {
    private enum Screen: Hashable { case merge, save, undo, permissions }
    @Environment(\.scenePhase) private var scenePhase
    @State private var screen: Screen = .merge
    @State private var start = Calendar.current.date(byAdding: .day, value: -7, to: Date())!
    @State private var end = Date()
    @State private var workouts: [HKWorkout] = []
    @State private var selectedIDs = Set<UUID>()
    @State private var preview: MergePreview?
    @State private var created: [HKWorkout] = []
    @State private var accessItems: [WriteAccessItem] = []
    @State private var historyMessage = "正在检查本应用生成的记录；也可以手动刷新。"
    @State private var busy = false
    @State private var status = "可先到“权限”授权读写；再到“合并”选择至少两条记录。所有功能入口始终显示。"
    @State private var confirmSave = false
    @State private var confirmUndo = false
    @State private var confirmClear = false
    @State private var undoTarget: HKWorkout?
    @State private var incomplete = false
    @State private var savedFingerprint: String?
    @State private var timeMode: MergeTimeMode = .continuous
    @State private var skipGeneratedCyclingLaps = false
    @State private var humidityInput = ""
    @State private var aqiInput = ""
    @State private var suppliedCondition: HKWeatherCondition = .none
    @State private var probe = HealthProbe()
    @State private var readCount: Int?
    @State private var acceptMissingRoutes = false
    @State private var auditReport = ""
    @State private var auditTitle = "已保存记录核对"
    @State private var showAudit = false
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知" }

    var body: some View {
        TabView(selection: $screen) {
            mergePage.tag(Screen.merge).tabItem { Label("合并", systemImage: "checklist") }
            savePage.tag(Screen.save).tabItem { Label("保存", systemImage: "square.and.arrow.down") }
            undoPage.tag(Screen.undo).tabItem { Label("撤回", systemImage: "arrow.uturn.backward") }
            permissionsPage.tag(Screen.permissions).tabItem { Label("权限", systemImage: "key") }
        }
        .disabled(busy)
        .overlay { if busy { ProgressView("正在处理，请保持手机解锁").padding().background(.regularMaterial).clipShape(RoundedRectangle(cornerRadius: 12)) } }
        .task { @MainActor in refreshRuntimeState(); await refreshHistory() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshRuntimeState() } }
        .sheet(isPresented: $showAudit) {
            NavigationStack {
                ScrollView { Text(auditReport).textSelection(.enabled).padding().accessibilityIdentifier("audit.report") }
                    .navigationTitle(auditTitle)
                    .toolbar { Button("完成") { showAudit = false }.accessibilityIdentifier("audit.close") }
            }
        }
        .confirmationDialog(preview?.mode.isContinuous == true ? "确认连续拼接？合并时间按所选方式调整并生成测量副本，可能重复统计或改变日期归属。原记录保留。" : "确认保存？原记录保留，可能重复计入统计或活动圆环。", isPresented: $confirmSave, titleVisibility: .visible) {
            Button("确认保存合并记录") { run(failureGuidance: "若保存已部分完成，请保留标记，先在“撤回”检查生成记录，不要重复保存。") {
                guard let preview else { throw ProbeFailure.message("尚未生成预览，请先到“合并”选择记录并预览。") }
                try await probe.requestWrite(for: preview.combined)
                let id = try await probe.saveMerge(preview)
                savedFingerprint = preview.fingerprint
                status = "保存完成：已将 \(preview.parts.count) 段生成一条新锻炼 \(id)。已复核 \(preview.combined.routes.reduce(0) { $0 + $1.count }) 个路线点；原记录保留，请在健身中核对地图、心率、总爬升和耗力。"
                await refreshHistory()
            } }
        }
        .confirmationDialog("撤回所选生成记录、路线及其新测量副本和平均耗力评分？原记录和原测量样本保留。", isPresented: $confirmUndo, titleVisibility: .visible) {
            Button("确认撤回", role: .destructive) { run(failureGuidance: "撤回可能尚未完整完成，请保留本机标记并检查残留；不要删除原记录或原测量。") {
                if let target = undoTarget { try await probe.withdraw(target.uuid) }
                else {
                    guard probe.pendingID != nil else { throw ProbeFailure.message("本机没有上次保存标记，请刷新列表后选择具体记录。") }
                    try await probe.withdraw()
                }
                status = "撤回完成。请在健身中确认该生成记录消失、原记录仍在。"
                savedFingerprint = nil; preview = nil
                await refreshHistory()
            } }
        }
        .confirmationDialog("仅在健康中确认无残留后清除标记。清除标记不会删除健康数据。", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("已核对无残留，清除标记") { probe.clearMarkerAfterManualCheck(); refreshRuntimeState() }
        }
    }

    private func page<Content: View>(_ title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        NavigationStack {
            List { content(); resultSection }
                .navigationTitle(title)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Text(version).font(.caption).foregroundStyle(.secondary) } }
        }
    }

    private var mergePage: some View {
        page("合并锻炼") {
            Section("读取原记录") {
                DatePicker("开始", selection: $start)
                DatePicker("结束", selection: $end)
                Text("仅骑行和步行，每次最多 200 条。超出时缩小日期范围。").font(.footnote)
                Button("授权读取并加载") { run { try await readWorkouts() } }.accessibilityIdentifier("merge.read")
            }
            Section("选择记录（已选 \(selectedIDs.count) 条）") {
                Picker("合并时间", selection: $timeMode) {
                    ForEach(MergeTimeMode.allCases) { Text($0.title).tag($0) }
                }.onChange(of: timeMode) { _, _ in preview = nil; savedFingerprint = nil; acceptMissingRoutes = false }
                Text(timeMode.isContinuous ? "压缩段间空隙，心率、轨迹和测量同步移动。保留段内暂停。"
                    : "保留真实起止时间，段间空隙计为暂停。")
                    .font(.footnote).foregroundStyle(.secondary)
                if workouts.isEmpty {
                    Text("尚未读到可选记录。请先读取，并检查日期范围与健康读取权限。").font(.footnote)
                }
                ForEach(workouts, id: \.uuid) { workout in
                    Button {
                        if selectedIDs.contains(workout.uuid) { selectedIDs.remove(workout.uuid) }
                        else { selectedIDs.insert(workout.uuid) }
                        preview = nil; savedFingerprint = nil; acceptMissingRoutes = false
                        clearWeatherInputs()
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: selectedIDs.contains(workout.uuid) ? "checkmark.circle.fill" : "circle").font(.title2)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(sport(workout)) · \(environment(workout))").font(.headline)
                                Text(workout.startDate.formatted(date: .abbreviated, time: .shortened))
                                Text(workoutListSummary(workout)).font(.caption).foregroundStyle(.secondary)
                            }
                        }.foregroundStyle(.primary)
                    }.accessibilityIdentifier("workout." + workout.uuid.uuidString)
                }
                Button("取消全部选择") {
                    selectedIDs = []; preview = nil; savedFingerprint = nil
                    clearWeatherInputs()
                }.disabled(selectedIDs.isEmpty)
                Button("核对所选原段的天气、来源和分段") { run {
                    let selected = workouts.filter { selectedIDs.contains($0.uuid) }
                    let report = try await probe.inspectOriginalPresentation(selected)
                    presentAudit("所选原段核对", report)
                } }.disabled(selectedIDs.isEmpty).accessibilityIdentifier("audit.originalPresentation")
                if timeMode.isContinuous && workouts.contains(where: {
                    selectedIDs.contains($0.uuid) && $0.workoutActivityType == .cycling
                        && $0.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == false
                }) {
                    Toggle("单段对照：仅保留原圈段", isOn: $skipGeneratedCyclingLaps)
                        .accessibilityIdentifier("merge.lapComparison")
                    Text("保留原分段事件和距离样本时序，用于和自动生成圈段的结果比较。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                DisclosureGroup("天气补录（可选）") {
                    Text("只填已从所选原段核对的天气值。补录仅用于自动读取缺失的字段。").font(.footnote)
                    TextField("湿度（%）", text: $humidityInput).keyboardType(.decimalPad)
                        .accessibilityIdentifier("weather.humidity")
                    TextField("空气质量指数", text: $aqiInput).keyboardType(.numberPad)
                        .accessibilityIdentifier("weather.aqi")
                    Picker("天气状况", selection: $suppliedCondition) {
                        Text("留空").tag(HKWeatherCondition.none)
                        Text("晴").tag(HKWeatherCondition.clear)
                        Text("多云").tag(HKWeatherCondition.partlyCloudy)
                        Text("阴").tag(HKWeatherCondition.cloudy)
                        Text("雨").tag(HKWeatherCondition.showers)
                    }.accessibilityIdentifier("weather.condition")
                }.accessibilityIdentifier("weather.supplement")
                Button("预览合并（\(selectedIDs.count) 段）") { run(failureGuidance: "本次仅准备预览，未写入或删除健康数据。") {
                    preview = nil; acceptMissingRoutes = false
                    let supplement = try WeatherSupplement(humidity: humidityInput, aqi: aqiInput, condition: suppliedCondition)
                    preview = try await probe.prepareMerge(workouts.filter { selectedIDs.contains($0.uuid) }, mode: timeMode,
                                                           heartSmoothing: true, weatherSupplement: supplement,
                                                           skipGeneratedCyclingLaps: skipGeneratedCyclingLaps)
                    status = "预览已生成，尚未保存。"
                    screen = .save
                } }.disabled(selectedIDs.count < 2).accessibilityIdentifier("merge.preview")
            }
        }
        .onChange(of: skipGeneratedCyclingLaps) { _, _ in
            preview = nil; savedFingerprint = nil; acceptMissingRoutes = false
        }
        .onChange(of: humidityInput) { _, _ in preview = nil; savedFingerprint = nil }
        .onChange(of: aqiInput) { _, _ in preview = nil; savedFingerprint = nil }
        .onChange(of: suppliedCondition) { _, _ in preview = nil; savedFingerprint = nil }
    }

    private var savePage: some View {
        page("预览与保存") {
            Section("写入授权") {
                Button("授权写入（不创建记录）") { run { try await authorizeWrite() } }.accessibilityIdentifier("save.authorize")
                Text("该入口无需先生成预览；只申请权限，不会创建锻炼或测量数据。").font(.footnote)
            }
            Section("合并预览") {
                if let preview {
                    previewSummary(preview)
                    Button("核对结束后 3 分钟的心率来源") { run {
                        presentAudit("预览训练后心率来源", try await probe.inspectPreviewRecovery(preview))
                    } }.accessibilityIdentifier("audit.previewRecovery")
                    if !preview.missingRouteSegments.isEmpty {
                        Text("第 \(preview.missingRouteSegments.map(String.init).joined(separator: "、")) 段未读到路线；可能原本没有路线或读取受限，保存后地图会缺少相应部分。请先检查路线读取权限并重新预览。").foregroundStyle(.orange)
                        Toggle("已核对原段没有路线，接受地图缺少相应部分", isOn: $acceptMissingRoutes)
                    }
                }
                else {
                    Text("尚未生成合并预览。请到“合并”读取并选择至少两条记录，再点预览。").accessibilityIdentifier("save.empty")
                    Button("去选择原记录") { screen = .merge }
                }
            }
            Section("保存为新记录") {
                Text(saveReason.isEmpty ? "预览已就绪。确认保存后新增一条记录，原记录保留，可能重复统计或影响活动圆环。" : saveReason).font(.footnote)
                Button("保存合并记录…") { confirmSave = true }
                    .disabled(!saveReason.isEmpty).accessibilityIdentifier("merge.save")
                Button("核对已保存记录的心率（只读）") { run {
                    guard let preview else { return }
                    status = try await probe.inspectMergeHeartRate(preview)
                } }.disabled(preview == nil)
            }
        }
    }

    private var saveReason: String {
        guard let preview else { return "需要先生成预览，保存按钮暂不可用；写入授权入口始终可用。" }
        if incomplete { return "上次保存未完整完成，请先到“撤回”检查和处理。" }
        if !preview.missingRouteSegments.isEmpty && !acceptMissingRoutes { return "有原段未读到路线；检查权限并重新预览，或核对后明确接受缺失。" }
        if savedFingerprint == preview.fingerprint { return "当前组合已保存，已阻止重复保存。可到“撤回”查看生成记录。" }
        return ""
    }

    @ViewBuilder private func previewSummary(_ preview: MergePreview) -> some View {
        Text("\(preview.parts.count) 段\(sport(preview.combined.workout)) · \(environment(preview.combined.workout))")
            .font(.headline).accessibilityIdentifier("preview.writeScope")
            .accessibilityValue("拟生成 1 条锻炼、\(preview.combined.routes.filter { !$0.isEmpty }.count) 条路线、\(preview.mode.isContinuous ? preview.combined.samples.count : 0) 条测量副本、\(preview.combined.effortScore == nil ? 0 : 1) 条耗力评分。原记录保留。")
        if preview.skipGeneratedCyclingLaps {
            Text("单段对照：仅保留原圈段").accessibilityIdentifier("preview.lapComparison")
        }
        SegmentCharts(preview: preview)
        LabeledContent("体能训练时间", value: duration(preview.plan.active)).foregroundStyle(.yellow)
        LabeledContent("经过时间", value: duration(preview.timeline.elapsed)).foregroundStyle(.yellow)
        LabeledContent("距离", value: quantity(preview.plan.distanceMeters.map { $0 / 1000 }, unit: "公里"))
            .foregroundStyle(.cyan).accessibilityIdentifier("preview.distance")
        LabeledContent("动态千卡", value: quantity(preview.plan.energyKcal, unit: "千卡"))
            .foregroundStyle(.pink).accessibilityIdentifier("preview.energy")
        if let ascent = preview.plan.ascentMeters { LabeledContent("总爬升高度", value: quantity(ascent, unit: "米")).foregroundStyle(.green) }
        if let effort = preview.combined.effortScore { LabeledContent("耗能", value: quantity(effort, unit: "分")).foregroundStyle(.cyan).accessibilityIdentifier("preview.effort") }
    }

    private var undoPage: some View {
        page("撤回生成记录") {
            Section("加载与恢复") {
                Text("仅撤回本工具生成的记录、路线、新测量副本和平均耗力评分；原记录、原测量和共享样本保留。").font(.footnote)
                Button("刷新本应用生成记录") { run { await refreshHistory(); status = historyMessage } }.accessibilityIdentifier("history.refresh")
                Text(historyMessage).font(.footnote).accessibilityIdentifier("history.state")
                Button("撤回上次生成记录…", role: .destructive) { undoTarget = nil; confirmUndo = true }
                    .disabled(probe.pendingID == nil).accessibilityIdentifier("history.undoLast")
                if probe.pendingID == nil { Text("本机没有上次保存标记。刷新后可从下方列表逐条撤回；入口不会因没有记录而隐藏。").font(.footnote) }
                if incomplete {
                    Text("上次保存尚未完成，请保留标记并优先检查。").foregroundStyle(.orange)
                    Button("已在健康中核对无残留，清除本机标记…") { confirmClear = true }
                }
            }
            Section("本应用生成的记录（\(created.count) 条可读取）") {
                if created.isEmpty { Text("当前列表为空。可能没有生成记录，也可能读取受限；不能据此判断原数据丢失。").font(.footnote) }
                ForEach(created, id: \.uuid) { workout in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(sport(workout)) · \(workout.startDate.formatted())").font(.headline)
                        Text("\(duration(workout.duration)) · \(workout.metadata?["WorkoutMergeSourceCount"] as? Int ?? 1) 段来源").font(.caption)
                        Text((workout.metadata?["WorkoutMergeTimeMode"] as? String).flatMap(MergeTimeMode.init(rawValue:))?.title ?? "合并时间方式未知").font(.caption)
                        Button("撤回这条生成记录…", role: .destructive) { undoTarget = workout; confirmUndo = true }.accessibilityIdentifier("history.undo." + workout.uuid.uuidString)
                    }
                }
            }
        }
    }

    private var permissionsPage: some View {
        page("健康权限") {
            Section("上次保存结果") {
                Button("仅对比合并时段的其他心率（只读）") { run {
                    presentAudit("合并时段心率核对", try await probe.inspectClockHeartOverlap())
                } }.accessibilityIdentifier("audit.clockHeart")
                Text("此项包含合并记录真实时间内其他来源的心率，仅统计该窗口内数量和范围；先验证接口能准确限时，不读取其他时段。").font(.footnote)
                Button("还原上次原段并预览（只读）") { run {
                    preview = try await probe.restoreLastPreview(); acceptMissingRoutes = false
                    savedFingerprint = probe.pendingID == nil ? nil : preview?.fingerprint
                    screen = .save; status = "已还原确切原段并生成预览，未新增或删除健康记录。"
                } }.accessibilityIdentifier("preview.restoreLast")
                Button("核对上次保存的统计、路线与心率（只读）") { run {
                    presentAudit("已保存记录核对", try await probe.inspectLastMerge())
                } }.accessibilityIdentifier("audit.lastMerge")
                Text("核对上次保存的合并记录及其确切原段。").font(.footnote)
                Button("核对上次训练后心率来源（只读）") { run {
                    presentAudit("训练后心率来源核对", try await probe.inspectRecoveryWindows())
                } }.accessibilityIdentifier("audit.recoverySources")
                Text("核对末段与合并记录结束后各 3 分钟的来源样本数。").font(.footnote)
            }
            Section("健康数据授权") {
                Button("授权读取并加载") { run { try await readWorkouts() } }.accessibilityIdentifier("request.read")
                Button("授权写入（不创建记录）") { run { try await authorizeWrite() } }.accessibilityIdentifier("request.write")
                Text("两个入口申请相同的健康读写项目；只加载数据或更新权限，不创建记录。请分别允许读取和写入，路线与耗力也需允许读取。").font(.footnote)
                Button("刷新写入权限状态（只读）") { refreshRuntimeState(); status = "已刷新写入状态；没有请求新权限或保存数据。" }
            }
            Section("当前写入状态") {
                Text("允许写入 \(accessItems.filter(\.allowed).count)/\(accessItems.count) 项。iOS 18 起增加耗力评分，完整列表为 12 项；保存时只要求所选记录实际需要的项目。").font(.footnote).accessibilityIdentifier("permission.writeSummary")
                ForEach(accessItems) { item in LabeledContent(item.name, value: item.status) }
                Text("写入状态不能用来判断读取权限。").font(.footnote)
            }
            Section("读取结果") {
                Text(readCount.map { "最近一次加载：\($0) 条锻炼。" } ?? "尚未加载原记录。")
                Text("系统不向应用提供读取权限的允许数量；以实际加载结果为准。写入状态不会阻止读取，读到零条也不代表你没有记录。").font(.footnote).accessibilityIdentifier("permission.readExplanation")
            }
            Section("仍未允许时") {
                Text("若系统不再弹出新授权页，请打开“健康”→“摘要”→头像→隐私下的 App，选择“锻炼合并助手”，检查所需写入开关。").font(.footnote)
            }
            Section("版本与安装信息") {
                LabeledContent("版本", value: version)
                Text(Bundle.main.bundleIdentifier ?? "安装标识未知").font(.caption).textSelection(.enabled)
                Text("用于核对当前打开的版本；不会读取账号、证书或其他应用信息。").font(.footnote)
            }
        }
    }

    private var resultSection: some View {
        Section("当前结果") {
            Text(status).textSelection(.enabled).accessibilityIdentifier("operation.result")
            DisclosureGroup("详细只读检查") {
                Button("检查权限与生成记录（只读）") { run { status = try await probe.inspectWriteState(); await refreshHistory() } }
            }
        }
    }

    @MainActor private func readWorkouts() async throws {
        preview = nil; selectedIDs = []; savedFingerprint = nil; acceptMissingRoutes = false
        clearWeatherInputs()
        skipGeneratedCyclingLaps = false
        try await probe.authorizeRead()
        workouts = try await probe.workouts(from: start, to: end)
        readCount = workouts.count
        await refreshHistory()
        status = workouts.isEmpty ? "读取完成但没有读到原记录，请检查日期范围和读取权限。" : "读取完成：\(workouts.count) 条。请选至少两条，同类型、同室内外属性且不重叠的记录。"
        screen = .merge
    }
    private func clearWeatherInputs() {
        humidityInput = ""
        aqiInput = ""
        suppliedCondition = .none
    }
    private func presentAudit(_ title: String, _ report: String) {
        auditTitle = title
        auditReport = report
        showAudit = true
    }

    private func workoutListSummary(_ workout: HKWorkout) -> String {
        let summary = "\(duration(workout.duration)) · \(workout.sourceRevision.source.name)"
        guard let meters = FitnessPresentationAudit.workoutDistance(workout) else { return summary }
        return summary + " · " + quantity(meters / 1_000, unit: "公里")
    }
    @MainActor private func authorizeWrite() async throws {
        if let preview {
            try await probe.requestWrite(for: preview.combined)
            status = "所选合并记录的写入权限已通过检查，未创建记录。"
        } else { status = try await probe.requestGeneralWrite() }
    }
    @MainActor private func refreshHistory() async {
        do {
            created = try await probe.createdWorkouts()
            historyMessage = created.isEmpty ? "刷新完成，未读到本应用生成的记录。尚不能区分没有记录与读取受限。" : "刷新完成，读到 \(created.count) 条本应用生成记录。"
        } catch { historyMessage = "刷新未完成：\(error.localizedDescription)。可先检查权限再刷新。" }
    }
    @MainActor private func refreshRuntimeState() { accessItems = probe.writeAccessItems(); incomplete = probe.hasIncompleteSave }
    private func sport(_ workout: HKWorkout) -> String { workout.workoutActivityType == .cycling ? "骑行" : "步行" }
    private func environment(_ workout: HKWorkout) -> String {
        guard let indoor = workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool else { return "室内外未知" }
        return indoor ? "室内" : "室外"
    }
    private func duration(_ value: TimeInterval) -> String {
        let seconds = max(0, Int(value.rounded()))
        return "\(seconds / 3600)小时\(seconds % 3600 / 60)分\(seconds % 60)秒"
    }
    private func quantity(_ value: Double?, unit: String) -> String { value.map { String(format: "%.2f %@", $0, unit) } ?? "未知" }
    private func run(failureGuidance: String? = nil, _ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task { @MainActor in
            defer { busy = false; refreshRuntimeState() }
            do { try await action() }
            catch {
                status = "操作未完成：\(error.localizedDescription)"
                if let failureGuidance { status += "\n\(failureGuidance)" }
            }
        }
    }
}
