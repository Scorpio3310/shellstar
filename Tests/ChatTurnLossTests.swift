import AppKit
import SwiftUI

// Why a finished turn was slow, and above all when nothing is said of it: every cause has a check beside it in which something else
// was the reason. Part of SHELLSTAR_TEST_ONLY=chatmodel; =whyslow runs these and the turn's other figures alone.

extension Tests {
    @MainActor static func chatTurnLoss() {
        lossWords()
        lossHeights()
    }

    // MARK: The words

    @MainActor private static func lossWords() {
        let read = ChatTurnLoss(cause: .read, seconds: 108, change: .effort, tokens: 40_800, engine: "oMLX")
        check(read.long == "1 min 48 s went to reading the chat again, after the effort changed" && read.middle == "1 min 48 s went to reading the chat again"
              && read.short == "read the chat again" && read.detail == "The model read 40,800 tokens a second time."
              && read.sentence == "1 min 48 s went to reading the chat again, after the effort changed.", "Reading again in words: whole, shorter, shortest, and its line in the tooltip")
        check(ChatTurnLoss(cause: .read, seconds: 300, change: .model, tokens: 212_000, requests: 6).detail == "The model read 212,000 tokens a second time, in 6 requests."
              && ChatTurnLoss(cause: .read, seconds: 300, change: .model).long == "5 min went to reading the chat again, after the model changed"
              && ChatTurnLoss(cause: .read, seconds: 61, change: .started("Claude Code")).long == "1 min 1 s went to reading the chat again, after Claude Code started again",
              "In several requests, and after another model or a new start")
        let both = ChatTurnLoss(cause: .loadedAndRead, seconds: 130, about: true, engine: "Ollama")
        check(both.long == "about 2 min 10 s went to loading the model and reading the chat again" && both.short == "loaded the model, read the chat again"
              && both.detail == "The model wasn't in memory when it was asked. How long Ollama keeps a resting model is its own setting, OLLAMA_KEEP_ALIVE. "
                + "Timed by the wait for its first word, as Ollama doesn't say what it does."
              && both.sentence.hasPrefix("About 2 min 10 s went"), "A load on Ollama: about how long, whose setting it is, and what the time is of")
        check(ChatTurnLoss(cause: .loaded, seconds: 72, engine: "oMLX").long == "1 min 12 s went to loading the model"
              && ChatTurnLoss(cause: .loaded, seconds: 72, engine: "oMLX").detail == "The model wasn't in memory when it was asked."
              && ChatTurnLoss(cause: .compacted, seconds: 100).long == "1 min 40 s went to compacting the conversation" && ChatTurnLoss(cause: .compacted, seconds: 100).detail == nil
              && ChatTurnLoss(cause: .waited("design-system"), seconds: 200).long == "waited 3 min 20 s for design-system first"
              && ChatTurnLoss(cause: .waited("design-system"), seconds: 200).short == "waited for design-system"
              && ChatTurnLoss(cause: .waited("design-system"), seconds: 200).detail == "The turn's time begins after the wait.", "Loading, compacting and the wait for another chat in words")
        let long = ChatTurnLoss.shortened("the-very-long-name-of-a-shop-with-a-garden")
        check(long.count == ChatTurnLoss.longest && long == "the-very-long-…with-a-garden" && ChatTurnLoss.shortened("design-system") == "design-system", "A long name is cut in its middle: \(long)")
        let every = [read, both] + [.loaded, .compacted, .waited("x")].map { ChatTurnLoss(cause: $0, seconds: 90) }
        check(every.allSatisfy { loss in ["because", "probably", "slow"].allSatisfy { !(loss.long + (loss.detail ?? "")).contains($0) } }, "Nothing is given as a reason that is none")
        // Said in tens of seconds where it is about, in minutes from ten on, and never more than what stands beside it.
        check(ChatTurnLoss.rounded(107.6, about: false, most: 161) == 108 && ChatTurnLoss.rounded(127, about: true, most: 186) == 130 && ChatTurnLoss.rounded(127, about: true, most: 128) == 120
              && ChatTurnLoss.rounded(640, about: false, most: 700) == 660 && ChatTurnLoss.rounded(640, about: false, most: 645) == 600 && ChatTurnLoss.rounded(599.7, about: false, most: 900) == 600
              && ChatTurnLoss.rounded(112.7, about: false, most: 112) == 112, "Rounded as it is said, and never past the turn's own time")
        check(!ChatTurnLoss.counts(59, of: 100) && ChatTurnLoss.counts(61, of: 300) && !ChatTurnLoss.counts(61, of: 2400) && ChatTurnLoss.counts(300, of: 10_800) && !ChatTurnLoss.counts(299, of: 10_800),
              "From a minute on, where it is a tenth of the turn, or five minutes")

        // MARK: The row
        let rows = ChatReplyFooter.rows("4:51 PM · 2 min 41 s · 38 tok/s", read)
        check(rows.map(\.text) == ["4:51 PM · 2 min 41 s · 38 tok/s · 1 min 48 s went to reading the chat again, after the effort changed",
                                   "4:51 PM · 2 min 41 s · 38 tok/s · 1 min 48 s went to reading the chat again", "4:51 PM · 2 min 41 s · 38 tok/s · read the chat again", "4:51 PM · 2 min 41 s · 38 tok/s"]
              && rows.map(\.whole) == [true, false, false, false] && ChatReplyFooter.rows("4:51 PM", nil) == [.init(text: "4:51 PM", whole: true)]
              && ChatReplyFooter.rows("4:51 PM", both).count == 3, "The row says as much as fits, down to what it says today, and as today where nothing is known")
        var figures = ChatTurnFigures(firstToken: 112, prefill: 380, generation: 38, output: 1204, cached: 0.05)
        check(ChatReplyFooter.help(took: 161, figures: figures) == "The turn took 2 min 41 s. " + figures.detail, "The tooltip without a cause is today's")
        figures.loss = read
        check(ChatReplyFooter.help(took: 161, figures: figures) == "The turn took 2 min 41 s. \(figures.detail)\nThe model read 40,800 tokens a second time."
              && ChatReplyFooter.help(took: 161, figures: figures, whole: false).hasPrefix("1 min 48 s went to reading the chat again, after the effort changed.\nThe turn took 2 min 41 s. ")
              && ChatReplyFooter.help(took: 161, figures: ChatTurnFigures(loss: ChatTurnLoss(cause: .compacted, seconds: 100))) == "The turn took 2 min 41 s.",
              "The tooltip: the whole sentence first where the row has less, then the figures, then the cause's own line")
        check(!ChatTurnFigures(loss: read).empty, "A turn of which only its loss is known has figures")
    }
}
