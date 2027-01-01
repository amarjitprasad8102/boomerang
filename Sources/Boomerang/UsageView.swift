import SwiftUI

enum UsageDisplay {
    static func dollars(_ nanoUSD: Int64) -> String {
        guard nanoUSD > 0 else { return "$0.00" }
        if nanoUSD < 1000 { return "<$0.000001" }
        let precision = nanoUSD < 1_000_000 ? 6 : (nanoUSD < 1_000_000_000 ? 4 : 2)
        return (Double(nanoUSD) / 1_000_000_000).formatted(.currency(code: "USD")
            .precision(.fractionLength(2...precision)).locale(Locale(identifier: "en_US")))
    }

    static func cost(_ totals: UsageTotals) -> String {
        if totals.incomplete && totals.nanoUSD == 0 { return "—" }
        return dollars(totals.nanoUSD)
    }
}

/// Live shortcut in the command bar. It only reads the current session.
struct SessionCostButton: View {
    @ObservedObject var meter: UsageMeter
    let open: () -> Void

    var body: some View {
        let totals = meter.session
        Button(action: open) {
            HStack(spacing: 5) {
                Image(systemName: totals.incomplete ? "exclamationmark.circle" : "chart.bar.fill")
                Text(UsageDisplay.cost(totals)).monospacedDigit()
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Brand.cyan)
            .padding(.horizontal, 9).frame(height: 24)
            .background(Capsule().fill(Brand.cyan.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .help(totals.incomplete ? "Partial USD estimate · Show Model & Usage" : "Estimated session cost in USD · Show Model & Usage")
        .accessibilityLabel("Model and usage, estimated session cost \(UsageDisplay.cost(totals))")
    }
}

private extension UsageCategory {
    var title: String {
        switch self {
        case .combinedInput: return "Text & screenshots"
        case .writes: return "Cache writes"
        case .text: return "Text input"
        case .image: return "Screenshots"
        case .audio: return "Voice input"
        case .cached: return "Cached input"
        case .output: return "Output & tools"
        case .transcription: return "Transcription"
        case .unpriced: return "Unpriced"
        }
    }
    var color: Color {
        switch self {
        case .combinedInput: return Brand.blue
        case .writes: return .indigo
        case .text: return Brand.blue
        case .image: return .indigo
        case .audio: return .teal
        case .cached: return .green
        case .output: return .blue
        case .transcription: return .purple
        case .unpriced: return .gray
        }
    }
}

struct AssistantModePicker: View {
    @Binding var selection: String

    var body: some View {
        Picker("Assistant mode", selection: $selection) {
            Text("Economy · GPT-6 Luna").tag(AssistantModel.economy)
            Text("Live · Realtime 2.1 mini").tag(AssistantModel.liveMini)
            Text("Live · Original Realtime").tag(AssistantModel.original)
            if !AssistantModel.choices.contains(selection) { Text(selection).tag(selection) }
        }
        .pickerStyle(.menu).controlSize(.regular).fixedSize()
            .labelsHidden()
    }
}

struct ModelUsageView: View {
    private enum Period { case session, today, month }
    @ObservedObject var meter: UsageMeter
    let connected: Bool
    @State private var period: Period = .session
    @State var showPrices = false

    @AppStorage("openaiModel") private var selected = AssistantModel.economy
    @AppStorage(UsageMeter.limitKey) private var limit = UsageMeter.defaultLimit
    private var model: String {
        if !connected && (showPrices || meter.requestedModel == nil) { return selected }
        return meter.reportedModel ?? meter.requestedModel ?? selected
    }
    private var economy: Bool { model == AssistantModel.economy }
    private var showingSession: Bool { connected || (!showPrices && meter.requestedModel != nil) }
    private var categories: [UsageCategory] {
        UsageCategory.allCases.filter {
            if totals.amounts[$0] != nil { return true }
            if $0 == .unpriced { return false }
            if economy { return [.combinedInput, .cached, .output].contains($0) }
            return ![.combinedInput, .writes].contains($0)
        }
    }
    private var transcriber: String { meter.reportedTranscription ?? LiveClient.transcriptionModel }
    private var totals: UsageTotals {
        switch period {
        case .session: return meter.session
        case .today: return meter.today
        case .month: return meter.month
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            preferences
            modelInfo
            if showPrices {
                rates
            } else {
                Picker("Usage period", selection: $period) {
                    Text(connected || meter.requestedModel == nil ? "Session" : "Last session").tag(Period.session)
                    Text("Today").tag(Period.today)
                    Text("This month").tag(Period.month)
                }
                .pickerStyle(.segmented)
                .controlSize(.regular)
                .frame(maxWidth: .infinity)
                TimelineView(.periodic(from: .now, by: 5)) { _ in
                    breakdown(totals)
                }
            }
            HStack {
                Button { showPrices.toggle() } label: {
                    Label(showPrices ? "Back to usage" : "Rates & tokens per $1",
                          systemImage: showPrices ? "chevron.left" : "dollarsign.circle")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.plain)
                Spacer()
                Link("OpenAI usage ↗", destination: URL(string: "https://platform.openai.com/usage")!)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 4).padding(.bottom, 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Mode").fontWeight(.medium)
                Spacer()
                AssistantModePicker(selection: $selected)
                    .disabled(connected)
            }
            Text(connected ? "Disconnect before changing mode or limit." :
                (selected == AssistantModel.economy ? "On-device voice. Screenshots only for tasks." : "Live mic audio and 10-second screenshots go to OpenAI."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Text("Monthly limit").fontWeight(.medium)
                Spacer()
                Text(UsageDisplay.cost(meter.month) + (meter.month.incomplete ? " partial" : " used")).monospacedDigit().foregroundStyle(.secondary)
                Picker("Monthly limit", selection: $limit) {
                    ForEach(UsageMeter.limits, id: \.self) { n in
                        Text(n == 0 ? "Off" : "$\(n)").tag(n)
                    }
                }
                .pickerStyle(.menu).controlSize(.regular).fixedSize().labelsHidden().disabled(connected)
            }
            if limit > 0 {
                ProgressView(value: min(1, Double(meter.month.nanoUSD) / (Double(limit) * 1e9)))
                    .tint(Brand.blue)
                Text("Estimated on this Mac each calendar month. Charges can exceed the limit before usage arrives.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12))
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(0.055)))
    }

    private var modelInfo: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(!showingSession ? "Selected model" : (connected ? "Session model" : "Last session"))
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text(meter.reportedModel != nil && showingSession ? "Reported by OpenAI" : "Configured")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }
            Text(verbatim: model)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if showingSession, let requested = meter.requestedModel, requested != model {
                Text("Requested \(requested)").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Transcription").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(verbatim: economy ? "On this Mac" : (showingSession ? transcriber : LiveClient.transcriptionModel))
                    .fontDesign(.monospaced).textSelection(.enabled)
                    .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(0.055)))
    }

    private func breakdown(_ value: UsageTotals) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(value.incomplete ? "Partial estimate · USD" : "Estimated cost · USD")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    Text(UsageDisplay.cost(value))
                        .font(.system(size: 27, weight: .semibold, design: .rounded))
                        .monospacedDigit().minimumScaleFactor(0.62).lineLimit(1)
                }
                Spacer(minLength: 5)
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(value.tokens.formatted()) tokens")
                        .font(.system(size: 13, weight: .semibold))
                    Text(value.tokensPerDollar.map { "≈ \($0.formatted()) tokens per $1" } ?? "Tokens per $1  —")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .monospacedDigit().padding(.top, 4)
            }
            if value.incomplete {
                Text("Some usage or rates were unavailable. Only priced events contribute to the dollar total.")
                    .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(categories, id: \.self) { category in
                        if let cost = value.amounts[category]?.nanoUSD, cost > 0 {
                            category.color.frame(width: proxy.size.width * CGFloat(cost) / CGFloat(max(value.nanoUSD, 1)))
                        }
                    }
                }
            }
            .frame(height: 5).background(.primary.opacity(0.09)).clipShape(Capsule())
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("Usage").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Tokens").gridColumnAlignment(.trailing)
                    Text("Est. USD").gridColumnAlignment(.trailing)
                }
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(categories, id: \.self) { category in
                    if category != .unpriced || value.amounts[category] != nil {
                        let amount = value.amounts[category] ?? UsageAmount()
                        GridRow {
                            HStack(spacing: 6) {
                                Circle().fill(category.color).frame(width: 7, height: 7)
                                Text(category.title)
                            }
                            Text(amount.tokens.formatted())
                            Text(category == .unpriced ? "—" : UsageDisplay.dollars(amount.nanoUSD))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .font(.system(size: 12)).monospacedDigit()
            if period == .session, let seconds = meter.sessionSeconds, seconds >= 1 {
                HStack {
                    Text("Connected")
                    Spacer()
                    Text("\(Int(seconds) / 60)m \(Int(seconds) % 60)s")
                    if !value.incomplete && seconds >= 30 {
                        Text("·  \(UsageDisplay.dollars(Int64(Double(value.nanoUSD) * 3600 / seconds)))/h")
                    }
                }
                .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            Divider()
            HStack(spacing: 4) {
                Text(value.responses == 1 ? "1 response" : "\(value.responses) responses")
                Text("·")
                Text(value.transcriptions == 1 ? "1 transcription" : "\(value.transcriptions) transcriptions")
                Spacer(minLength: 0)
                Text("This Mac")
                    .help("Tracking since \(meter.trackingSince.formatted(date: .abbreviated, time: .omitted))")
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(0.055)))
    }

    private var rates: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow {
                    Text("Token type").frame(maxWidth: .infinity, alignment: .leading)
                    Text("USD / 1M").gridColumnAlignment(.trailing)
                    Text("Per $1").gridColumnAlignment(.trailing)
                }
                .foregroundStyle(.secondary)
                if economy {
                    rate("Text & image input", 100)
                    rate("Cached input", 10)
                    rate("Cache write · 30 min", 125)
                    rate("Cache write · 12 hr", 250)
                    rate("Output", 500)
                } else if let rates = TokenRates.realtime(model) {
                    rate("Text input", rates.text)
                    rate("Image input", rates.image)
                    rate("Audio input", rates.audio)
                    rate("Cached text", rates.cachedText)
                    rate("Cached images", rates.cachedImage)
                    rate("Cached audio", rates.cachedAudio)
                    rate("Text output", rates.output)
                } else {
                    Text("Realtime rate unavailable").gridCellColumns(3)
                }
                if economy {
                    Text("Standard short context rates").gridCellColumns(3)
                } else if let rates = TokenRates.transcription(showingSession ? transcriber : LiveClient.transcriptionModel) {
                    rate("Transcription · audio", rates.audio)
                    rate("Transcription · text", rates.text)
                    rate("Transcription · output", rates.output)
                } else {
                    Text("Transcription rate unavailable").gridCellColumns(3)
                }
            }
            .font(.system(size: 11)).monospacedDigit()
            Text("Each rate assumes just that token type. Your estimate reflects the mix of tokens you've used, including cached input.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Estimates cover Boomerang sessions on this Mac since \(meter.trackingSince.formatted(date: .abbreviated, time: .omitted)). OpenAI billing can differ.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Link("OpenAI API pricing ↗", destination: URL(string: "https://developers.openai.com/api/docs/pricing")!)
                .font(.system(size: 11, weight: .medium))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(0.055)))
    }

    private func rate(_ label: String, _ nanoUSD: Int64) -> some View {
        GridRow {
            Text(label)
            Text(UsageDisplay.dollars(nanoUSD * 1_000_000))
            Text((1_000_000_000 / nanoUSD).formatted())
        }
    }
}
