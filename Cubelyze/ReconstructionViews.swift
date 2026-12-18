import SwiftUI

/// Reconstruction actions that are rarely needed: kept in one menu beside the solve time.
struct ReconstructionMenu: View {
    @ObservedObject var playback: PlaybackModel

    var body: some View {
        Menu {
            Button(playback.reconstruction == nil ? "Reconstruct Moves" : "Reconstruct Again…", action: playback.reconstruct)
                .disabled(!playback.canReconstruct)
            Button("Import Reconstruction…", action: playback.importReconstruction)
            Button("Export Reconstruction…", action: playback.exportReconstruction).disabled(playback.reconstruction == nil)
            if let origin = playback.reconstruction?.origin, origin.kind == "astra" {
                Divider()
                Text("Made by \(origin.model ?? "Astra")\(origin.effort.map { " · \($0) effort" } ?? "")")
            }
            Divider()
            Button("Remove Reconstruction", role: .destructive, action: playback.clearReconstruction)
                .disabled(playback.reconstruction == nil)
        } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Reconstruction")
    }
}

/// The one reconstruction line under the solve time: progress while running, a button when there is
/// nothing yet, and otherwise only what needs attention.
struct ReconstructionStatus: View {
    @ObservedObject var playback: PlaybackModel
    @ObservedObject var runner: ReconstructionRunner

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if playback.isReconstructingSelected {
                running
            } else if let replay = playback.replay, playback.reconstruction != nil {
                attention(replay)
            } else {
                HStack(spacing: 6) {
                    Button("Reconstruct Moves", action: playback.reconstruct)
                        .buttonStyle(.borderedProminent).disabled(!playback.canReconstruct)
                        .help("Recover the moves from the video. Takes a few minutes and uses your ChatGPT plan through Codex.")
                    if runner.isRunning { Text("Busy with another solve").font(.caption).foregroundStyle(.secondary) }
                }
                .controlSize(.small)
            }
            if let error = runner.lastError, !runner.isRunning, runner.solveID == playback.selectedSolveID {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var running: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(runner.status ?? "Reconstructing…").font(.callout).lineLimit(1)
            Spacer()
            if let start = runner.startedAt {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(PlaybackModel.timestamp(context.date.timeIntervalSince(start)).components(separatedBy: ".").first ?? "")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Button("Stop", action: runner.cancel).controlSize(.small)
        }
        .help("Safe to switch solves; the result is saved to this one.")
    }

    @ViewBuilder private func attention(_ replay: ReplayTimeline) -> some View {
        let warning: (String, Color)? = {
            switch replay.status {
            case .verified: return nil
            case .derived: return ("Unverified: add the scramble to check the moves", .secondary)
            case .partial(let from): return ("Moves only from \(PlaybackModel.timestamp(from))", .orange)
            case .mismatch: return ("These moves don't solve the scramble", .red)
            case .empty: return ("No moves recovered", .red)
            }
        }()
        if let warning {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                StatusDot(color: warning.1)
                Text(warning.0).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
        if !replay.parseErrors.isEmpty {
            Text("\(replay.parseErrors.count) move\(replay.parseErrors.count == 1 ? "" : "s") could not be read")
                .font(.caption).foregroundStyle(.orange).help(replay.parseErrors.joined(separator: "\n"))
        }
        if playback.reconstructionDiffersFromPhases {
            Button("Apply Phases & Cases", action: playback.applyReconstruction)
                .buttonStyle(.borderedProminent).controlSize(.small)
                .help("Replace phase timings and cases with the ones the moves prove, and add pauses, rotations and suggested regrips")
        }
        ForEach(Array((playback.reconstruction?.unresolved ?? []).enumerated()), id: \.offset) { _, gap in
            Button { playback.seek(to: gap.start) } label: {
                Text("Unresolved \(PlaybackModel.timestamp(gap.start))–\(PlaybackModel.timestamp(gap.end))")
                    .font(.caption).foregroundStyle(.orange)
            }
            .buttonStyle(.plain).help(gap.reason ?? "")
        }
    }
}

extension ReplayTimeline.Status {
    var badge: (text: String, color: Color, help: String) {
        switch self {
        case .verified: return ("Verified", .green, "The scramble plus these moves solves the cube")
        case .derived: return ("Unverified", .secondary, "Consistent with the solved finish; add the scramble to verify")
        case .partial: return ("Partial", .orange, "Only the end of the solve was reconstructed")
        case .mismatch: return ("Mismatch", .red, "These moves don't solve the entered scramble")
        case .empty: return ("No moves", .red, "")
        }
    }
}

/// A phase's reconstructed moves with their count and speed, for the phase inspector.
struct PhaseMoves: View {
    @ObservedObject var playback: PlaybackModel
    let segment: SolveSegment

    var body: some View {
        if let replay = playback.replay {
            let steps = replay.steps.filter { $0.start >= segment.start - 0.0005 && $0.start < segment.end - 0.0005 }
            if !steps.isEmpty {
                let stats = MoveStats(timeline: replay, start: segment.start, end: segment.end)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(stats.turns) turns · \(String(format: "%.2f", stats.tps)) TPS")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Button { playback.seek(to: steps[0].start) } label: {
                        Text(CubeMove.notation(steps.map(\.move)))
                            .font(.system(.callout, design: .monospaced))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Jump to the first move")
                }
            }
        }
    }
}
