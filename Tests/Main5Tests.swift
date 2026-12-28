// The main checks, part 5: Tests/SwiftTests.swift calls them. In files of their own, so that they are compiled side by side.
import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

extension Tests {
    // MARK: Loading and unloading

    static func models(_ temp: URL) async throws {
        let gb = gigabyte
        let parsed = try Catalog.parse(memory, tool: "claude", settings: LocalSettings(), defaultID: "", uptime: 1010.5, now: now)
        func model(_ id: String) -> Model { parsed.model(id)! }
        check(parsed.ceiling == 48 * gb && parsed.used == 22 * gb && parsed.loadRate == 2.5,
              "The memory limit, what is in use and oMLX's own load speed are read")
        check(model("big").footprint == 22 * gb && model("big").memory == 22 * gb && model("idle").size == 15 * gb
              && model("idle").footprint == nil && model("idle").memory == 15 * gb,
              "A loaded model has its live footprint, one on disk what loading it would take")
        check(parsed.memory(model("big")) == "22 of 48 GB" && parsed.memory(model("idle")) == "needs 15 of 48 GB",
              "Memory is set against the limit")
        check(parsed.fits(model("idle")) && !parsed.fits(model("huge")) && parsed.memory(model("huge")) == "needs 60 GB, limit 48 GB",
              "A model larger than the limit says so before anyone tries to load it")
        check(model("odd").size == nil && model("odd").footprint == nil && parsed.memory(model("odd")).isEmpty && parsed.fits(model("odd")),
              "A size that is not a number costs that one figure, not the model list")
        check(model("warming").loading && model("warming").since == now.addingTimeInterval(-10) && model("idle").since == nil,
              "A load in progress is dated by oMLX's clock, which counts from the start of this Mac")
        check(Catalog.started(1000.5, uptime: 900, now: now) == nil && Catalog.started(1.78e9, uptime: 1010, now: now) == nil
              && Catalog.started(nil, uptime: 1010, now: now) == nil && Catalog.started(10, uptime: 9000, now: now) == nil,
              "A stamp that cannot be from that clock is not used")
        check(parsed.loadTime(model("idle")) == 37.5 && parsed.loadTime(model("odd")) == nil, "A usual load time needs a size and a measured speed")
        var open = parsed
        open.ceiling = nil
        open.loadRate = nil
        check(open.memory(model("idle")) == "needs 15 GB" && open.memory(model("big")) == "22 GB" && open.fits(model("huge"))
              && open.loadTime(model("idle")) == nil, "Without a limit or a measured speed nothing is made up")
        let plain = try Catalog.parse(Data(#"{"final_ceiling":0,"models":[{"id":"a","loaded":true,"max_context_window":262144}]}"#.utf8),
                                      tool: "claude", settings: LocalSettings(), defaultID: "")
        check(plain.ceiling == nil && plain.used == 0 && plain.loadRate == nil && plain.models[0].memory == nil && plain.models[0].loaded,
              "An oMLX that reports no memory still lists its models")
        let helped = try Catalog.parse(Data(#"""
            {"models":[{"id":"a","loaded":true},{"id":"e","model_type":"embedding","loaded":true},{"id":"h","is_helper":true,"loaded":true},
                       {"id":"x","is_hidden":true},{"id":"r","model_type":"reranker","loaded":false}]}
            """#.utf8), tool: "claude", settings: LocalSettings(), defaultID: "")
        check(helped.models.map(\.id) == ["a"] && helped.unlisted == 2 && plain.unlisted == 0 && parsed.unlisted == 0,
              "Loaded models that the list leaves out are counted: they answer requests too")
        check(Catalog.bytes(512 << 20) == "512 MB" && Catalog.bytes(19756849561) == "18.4 GB" && Catalog.bytes(48 * gb) == "48 GB"
              && Catalog.bytes(0) == "0 MB" && Catalog.share(512 << 20, of: 48 * gb) == "512 MB of 48 GB"
              && Catalog.share(19756849561, of: 48 * gb) == "18.4 of 48 GB", "Memory is written in the units oMLX uses")

        // What oMLX answers to a load or an unload, status by status.
        func said(_ text: String) -> Data { try! JSONSerialization.data(withJSONObject: ["detail": text]) }
        check(Catalog.outcome(.load, code: 200, data: Data(#"{"status":"ok","message":"Already loaded: idle"}"#.utf8)) == .done
              && Catalog.outcome(.unload, code: 200, data: Data(#"{"status":"ok"}"#.utf8)) == .done, "200 means the model is loaded, or gone")
        check(Catalog.outcome(.unload, code: 202, data: Data(#"{"status":"unloading"}"#.utf8)) == .pending,
              "202 means oMLX is still stopping replies before the model goes")
        check(Catalog.outcome(.unload, code: 400, data: said("Model not loaded: idle")) == .done, "400: a model that was not loaded needs no unloading")
        let refusals = [(404, "Model not found: idle"),
                        (507, "Model 'huge' (60.00GB) does not fit under the memory ceiling (48.00GB). Free system memory."),
                        (409, "Model 'idle' is already being loaded"), (500, "Metal ran out of memory")]
        check(refusals.allSatisfy { Catalog.outcome(.load, code: $0.0, data: said($0.1)) == .failed($0.1) },
              "A load that is refused is reported in oMLX's own words: 404, 507, 409 and 500")
        check(Catalog.outcome(.unload, code: 404, data: said("Model not found: idle")) == .failed("Model not found: idle")
              && Catalog.outcome(.unload, code: 409, data: said("Model still loading: idle")) == .failed("Model still loading: idle"),
              "So is an unload: 404 and 409")
        func plainWords(_ change: Catalog.Change, _ code: Int) -> String {
            if case .failed(let text) = Catalog.outcome(change, code: code, data: Data("<html>oops</html>".utf8)) { return text }
            return ""
        }
        check([404, 409, 500, 503, 507].allSatisfy { !plainWords(.load, $0).isEmpty && !plainWords(.load, $0).contains("oops") }
              && plainWords(.load, 507).contains("memory") && plainWords(.unload, 500).contains("unload") && plainWords(.load, 202).contains("202"),
              "An answer without a detail still gets a plain sentence")
        check(Catalog.outcome(.load, code: 401, data: said("Invalid API key")) == .failed("Check the oMLX API key")
              && Catalog.outcome(.unload, code: 403, data: Data()) == .failed("Check the oMLX API key"), "A refused key is named as that")
        check(Catalog.detail(said("  two\n\tlines \u{7} here ")) == "two lines here"
              && Catalog.detail(said(String(repeating: "x", count: 900)))?.count == 280
              && Catalog.detail(Data(#"{"detail":[{"msg":"field required"}]}"#.utf8)) == nil && Catalog.detail(said(" ")) == nil,
              "The detail is shown as one tidy line of bounded length")
        check(Catalog.activity(Data(#"{"active_requests":1,"waiting_requests":2}"#.utf8)) == 3
              && Catalog.activity(Data(#"{"active_requests":0,"waiting_requests":0}"#.utf8)) == 0
              && Catalog.activity(Data(#"{"status":"ok"}"#.utf8)) == nil && Catalog.activity(Data("nope".utf8)) == nil,
              "Requests being answered and requests in the queue both count, and no answer is not zero")
        // What oMLX keeps for its live displays: a row for each request a model reads or writes.
        let busyNow = Data(#"""
            {"active_models":{"total_active_requests":3,"models":[
              {"id":"big","active_requests":3,"is_loading":false,
               "prefilling":[{"request_id":"a","processed":900,"total":24000,"speed":3154.4,"phase":"prefill"}],
               "generating":[{"request_id":"b","generated_tokens":50,"tokens_per_second":436.5},
                             {"request_id":"c","generated_tokens":9,"tokens_per_second":435.1},
                             {"request_id":"d","tokens_per_second":null},{"request_id":"e","tokens_per_second":-4},"junk"]},
              {"id":"idle","active_requests":0,"prefilling":[],"generating":[]},
              {"id":"reading","prefilling":[{"speed":12}],"generating":[]},
              {"id":"","generating":[{"tokens_per_second":9}]},
              {"generating":[{"tokens_per_second":9}]}, 7]}}
            """#.utf8)
        let paces = Catalog.pace(busyNow) ?? [:]
        check(paces.count == 2 && abs((paces["big"]?.generation ?? 0) - 871.6) < 0.001 && paces["big"]?.prompt == 3154.4
              && paces["reading"] == Pace(generation: 0, prompt: 12),
              "The speed of this moment is each model's replies added up and its prompts added up, and a model at rest is left out")
        check(Catalog.pace(Data(#"{"active_models":{"models":[]}}"#.utf8)) == [:] && Catalog.pace(Data(#"{"active_models":{}}"#.utf8)) == nil
              && Catalog.pace(Data(#"{"detail":"Not Found"}"#.utf8)) == nil && Catalog.pace(Data("nope".utf8)) == nil
              && Catalog.pace(Data(#"{"active_models":{"models":[{"id":"x","generating":[{"tokens_per_second":1e400}]}]}}"#.utf8)) != ["x": Pace(generation: .infinity)],
              "Nothing at work is an empty answer, and an answer that is not the list is none at all")

        // The same over HTTP, against a stand-in on a loopback port of its own.
        let stub = try StubServer()
        var local = LocalSettings()
        local.port = stub.port
        local.token = "test-key"
        stub.answers.withLock {
            $0 = ["GET /health": (200, #"{"status":"healthy","default_model":"big"}"#),
                  "GET /v1/models/status": (200, String(decoding: memory, as: UTF8.self)),
                  "GET /api/status": (200, #"{"status":"ok","active_requests":2,"waiting_requests":1,"models_loading":0}"#),
                  "POST /v1/models/idle/load": (200, #"{"status":"ok","model_id":"idle","message":"Loaded idle"}"#),
                  "POST /v1/models/huge/load": (507, #"{"detail":"Model 'huge' (60.00GB) does not fit under the memory ceiling (48.00GB)."}"#),
                  "POST /v1/models/big/unload": (202, #"{"status":"unloading","model_id":"big"}"#),
                  "POST /v1/models/idle/unload": (400, #"{"detail":"Model not loaded: idle"}"#),
                  "POST /v1/models/a%2Fb%3Fc%20d%23e/load": (409, #"{"detail":"Model 'a/b?c d#e' is already being loaded"}"#),
                  "POST /v1/models/moved/load": (307, "{}")]
        }
        let fetched = await Catalog.fetch("claude", settings: local)
        check(fetched.state == .ready && fetched.ceiling == 48 * gb && fetched.model("idle")?.size == 15 * gb
              && fetched.model("warming")?.loading == true, "The model list arrives with its memory figures")
        // A load answers only when the model is in memory. Three seconds is longer than any other request may take.
        stub.delays.withLock { $0 = ["POST /v1/models/idle/load": 3] }
        check(await Catalog.change(.load, "idle", settings: local) == .done, "A load is waited for, past the time other requests get")
        check(await Catalog.change(.load, "huge", settings: local)
              == .failed("Model 'huge' (60.00GB) does not fit under the memory ceiling (48.00GB)."), "507 arrives with oMLX's reason")
        var answers = [await Catalog.change(.unload, "big", settings: local), await Catalog.change(.unload, "idle", settings: local),
                       await Catalog.change(.unload, "gone", settings: local)]
        check(answers == [.pending, .done, .failed("Not Found")], "Unload: 202, 400 and 404 over HTTP")
        check(await Catalog.change(.load, "a/b?c d#e", settings: local) == .failed("Model 'a/b?c d#e' is already being loaded"),
              "The model id travels as one percent-encoded path segment")
        check(await Catalog.activity(settings: local) == 3, "Requests in flight are read from /api/status")
        // An error page can have the same fields. Read as an answer it would say nothing is in flight, and unload without asking.
        stub.answers.withLock { $0["GET /api/status"] = (503, #"{"active_requests":0,"waiting_requests":0}"#) }
        check(await Catalog.activity(settings: local) == nil, "An answer that is not 200 says nothing about requests")
        var asked = stub.asked.withLock { $0 }
        check(asked.filter { !$0.hasPrefix("GET /health") }.allSatisfy { $0.hasSuffix("| Authorization: Bearer test-key") }
              && asked.contains("GET /health") && asked.count == 10, "The key goes with every request except the health check")
        if case .failed(let text) = await Catalog.change(.load, "moved", settings: local) {
            check(text.contains("307") && !stub.asked.withLock { $0.contains { $0.contains("/elsewhere") } }, "A redirect is not followed")
        } else { fatalError("FAILED: A redirect is not followed") }
        stub.answers.withLock { $0["GET /admin/api/activity"] = (200, String(decoding: busyNow, as: UTF8.self)) }
        let paced = await Catalog.pace(settings: local)
        check(paced?["big"]?.prompt == 3154.4 && stub.asked.withLock { $0.last } == "GET /admin/api/activity | Authorization: Bearer test-key",
              "The speeds of this moment are read from /admin/api/activity, with the key")
        stub.answers.withLock { $0["GET /admin/api/activity"] = (401, String(decoding: busyNow, as: UTF8.self)) }
        let refused = await Catalog.pace(settings: local)
        stub.answers.withLock { $0["GET /admin/api/activity"] = nil }
        let absent = await Catalog.pace(settings: local)
        check(refused == nil && absent == nil, "An oMLX that refuses, or has no such list yet, says nothing about speed")
        asked = stub.asked.withLock { $0 }
        var remote = local
        remote.host = "192.168.1.20"
        answers = [await Catalog.change(.load, "idle", settings: remote), await Catalog.change(.unload, "idle", settings: remote)]
        var active = await Catalog.activity(settings: remote)
        let afar = await Catalog.pace(settings: remote)
        check(answers == [.failed("Use a local oMLX server"), .failed("Use a local oMLX server")] && active == nil && afar == nil
              && stub.asked.withLock { $0 } == asked, "Nothing is sent to a server that is not on this Mac")
        var gone = local
        gone.port = 1
        answers = [await Catalog.change(.load, "idle", settings: gone), await Catalog.change(.load, "idle", settings: nil)]
        active = await Catalog.activity(settings: gone)
        check(answers == [.failed("oMLX is not running"), .failed("Check oMLX settings and server response")] && active == nil,
              "A server that is not there, or settings that cannot be read, are said in the window's own words")
        stub.stop()

        // The window: what it shows and allows while a model is on its way in or out.
        let fake = FakeServer(parsed)
        let folder = temp.appendingPathComponent("Memory")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let window = PickerState(store: Store(temp.appendingPathComponent("memory-settings")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in fake.fetch() }, services: fake.services(inert))
        await window.refresh()
        window.choose(folder.path)
        window.pickModel("idle")
        await window.settled()
        func current(_ id: String) -> Model { window.catalog.model(id)! }
        func calls() -> [String] { fake.calls.withLock { $0 } }
        func press(_ letter: String) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                         characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0)!
            _ = window.key(event)
        }
        check(window.facts(current("idle")) == ["On disk", "needs 15 of 48 GB"] && window.facts(current("big")) == ["Loaded", "22 of 48 GB"]
              && window.facts(current("huge")) == ["Too large", "needs 60 GB, limit 48 GB"] && window.facts(current("odd")) == ["On disk"]
              && window.facts(current("tiny")).first == "Unavailable", "The status row says where the model is and what it takes")
        var crowded = window.catalog
        crowded.used = 40 * gb
        window.apply(crowded)
        check(window.explanation(current("idle")).contains("Needs about 15 GB") && window.explanation(current("idle")).contains("40 GB in use")
              && window.explanation(current("idle")).contains("unload another model") && window.explanation(current("big")).contains("Uses 22 GB"),
              "Its tooltip adds what is in use, and that a load may push another model out")
        await window.refresh()
        check(window.enabled(.load) && window.title(.load) == "Load Model" && window.canChange(current("idle"))
              && !window.canChange(current("warming")) && !window.canChange(current("small"))
              && !window.explanation(current("idle")).contains("unload another"),
              "Load applies to a model on disk. One that is loading is left alone, and so is one too small for Claude Code")
        // oMLX does one thing at a time. An unload asked for while "warming" loads would wait behind that load,
        // longer than the app waits for an answer, and be reported as failed although oMLX still does it.
        let free = "Free the memory this model uses", wait = "oMLX is loading a model. Unload this one when that has finished."
        window.toggleLoaded("big")
        window.show(.models)
        window.highlightedModel = "big"
        press("l")
        window.show(.projects)
        check(!window.canChange(current("big")) && !window.canChange(current("tiny")) && window.hint(current("big")) == wait
              && window.hint(current("idle")) == "Load the model now" && window.hint(current("idle"), load: "Sooner") == "Sooner"
              && window.transitions.isEmpty && calls().isEmpty,
              "While oMLX loads a model, no other can be unloaded: not by the button, not by L, and the tooltip says why")
        // The rest is tried without that load, until the checks that are about it.
        func set(_ model: Model) { fake.catalog.withLock { list in list.models[list.models.firstIndex { $0.id == model.id }!] = model } }
        fake.catalog.withLock { $0.mark("warming", loaded: false) }
        await window.refresh()
        check(window.canChange(current("big")) && window.canChange(current("tiny")) && window.hint(current("big")) == free,
              "When the load has finished they can, also one too small for Claude Code, which can only be unloaded")

        // A load that takes a while.
        fake.held.withLock { $0 = true }
        window.perform(.load)
        check(window.transitions["idle"] == .loading && window.loading(current("idle")) && !window.canChange(current("idle"))
              && !window.enabled(.load) && window.progress(current("idle")) == "Loading… about 40 s left",
              "While it loads the row says so, with an estimate from oMLX's own measurements, and offers nothing")
        window.perform(.load)
        window.toggleLoaded("idle")
        window.perform(.load)
        window.toggleLoaded("big")
        try await Task.sleep(for: .milliseconds(60))
        check(calls() == ["load idle"] && window.enabled(.newChat) && window.transitions["idle"] == .loading
              && !window.canChange(current("big")) && window.hint(current("big")) == wait && window.canChange(current("huge")),
              "A second request for the same model is ignored, and so is an unload of another. A chat can still be started")
        fake.held.withLock { $0 = false }
        await window.settled()
        check(window.chosen?.loaded == true && window.chosen?.estimated == false && window.transitions.isEmpty
              && window.title(.load) == "Unload Model" && window.facts(current("idle")) == ["Loaded", "15 of 48 GB"] && window.notice.isEmpty,
              "Once it is loaded the row offers Unload, and the context window is no longer an estimate")
        for (code, words) in refusals {
            fake.script.withLock { $0 = [Catalog.outcome(.load, code: code, data: said(words))] }
            window.toggleLoaded("huge")
            await window.settled()
            check(window.notice == words && window.transitions.isEmpty && !current("huge").loaded && window.canChange(current("huge")),
                  "A load refused with \(code) shows oMLX's reason and leaves the model as it was")
        }

        // Unloading stops replies in flight, so it asks first when there are any.
        window.perform(.load)
        await window.settled()
        check(calls().last == "unload idle" && window.unloadRequest == nil && window.chosen?.loaded == false
              && window.title(.load) == "Load Model" && window.notice.isEmpty, "With nothing in flight, Unload unloads without asking")
        window.perform(.load)
        await window.settled()
        fake.active.withLock { $0 = 2 }
        window.perform(.load)
        await window.settled()
        // "big" and "tiny" are loaded too, and oMLX counts the requests for all of them together.
        check(window.unloadRequest == UnloadRequest(id: "idle", active: 2, shared: true) && window.transitions["idle"] == .checking
              && window.unloadRequest?.message == "oMLX is answering 2 requests right now. If any is for this model, unloading stops that reply, "
                  + "which can cut off a reply another app is waiting for."
              && !window.canChange(current("idle")) && calls().last == "load idle",
              "With requests in flight it asks in plain words, without saying they are this model's, and has sent nothing yet")
        window.cancelUnload()
        check(window.unloadRequest == nil && window.transitions.isEmpty && window.chosen?.loaded == true && calls().last == "load idle",
              "Cancel leaves the model loaded")
        window.perform(.load)
        await window.settled()
        window.confirmUnload()
        await window.settled()
        check(calls().last == "unload idle" && window.chosen?.loaded == false && window.unloadRequest == nil && window.transitions.isEmpty,
              "Unload in the question unloads")
        window.perform(.load)
        await window.settled()
        window.perform(.load)
        await window.settled()
        let question = window.unloadRequest
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                     characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                      characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!
        check(question != nil && !window.key(enter) && !window.key(escape) && window.unloadRequest == question && calls().last == "load idle",
              "While the question is up, Return and Escape are its own")
        window.cancelUnload()
        window.confirmUnload(question)
        window.confirmUnload(question)
        await window.settled()
        check(calls().suffix(2) == ["load idle", "unload idle"] && window.chosen?.loaded == false && window.transitions.isEmpty,
              "An answer counts even when the question was taken down a moment before it, and counts once when it comes twice")
        // The only loaded model: a request can only be its own.
        let others = [current("big"), current("tiny")]
        fake.catalog.withLock { $0.mark("big", loaded: false); $0.mark("tiny", loaded: false) }
        window.perform(.load)
        await window.settled()
        window.perform(.load)
        await window.settled()
        check(window.unloadRequest == UnloadRequest(id: "idle", active: 2)
              && window.unloadRequest?.message == "oMLX is answering 2 requests right now. Unloading the model stops any reply in progress, "
                  + "which can cut off a reply another app is waiting for.", "With one model loaded the question says what unloading stops")
        window.cancelUnload()
        fake.catalog.withLock { $0.unlisted = 1 }
        await window.refresh()
        window.perform(.load)
        await window.settled()
        check(window.unloadRequest == UnloadRequest(id: "idle", active: 2, shared: true), "A loaded helper or embedding model is another model")
        // A load that begins while the question is up: in oMLX's own window, or with the first prompt of a chat.
        let raised = window.unloadRequest
        var busy = window.catalog
        busy.models[busy.models.firstIndex { $0.id == "huge" }!].loading = true
        window.apply(busy)
        window.confirmUnload(raised)
        await window.settled()
        check(calls().last == "load idle" && window.chosen?.loaded == true && window.transitions.isEmpty && window.unloadRequest == nil
              && window.notice == "idle is still loaded: oMLX began to load a model. Unload when that has finished.",
              "An answer that arrives after oMLX began a load is not sent, and the window says so")
        // The same while oMLX is still being asked about its requests.
        fake.catalog.withLock { $0.unlisted = 0 }
        others.forEach(set)
        await window.refresh()
        fake.asking.withLock { $0 = true }
        window.perform(.load)
        window.apply(busy)
        fake.asking.withLock { $0 = false }
        await window.settled()
        check(calls().last == "load idle" && window.transitions.isEmpty && window.unloadRequest == nil
              && window.notice.hasPrefix("idle is still loaded: oMLX began to load"), "Nor is an unload sent when the load began just before it")
        await window.refresh()

        // oMLX can take seconds to say what it is answering, and the window is not held meanwhile.
        fake.asking.withLock { $0 = true }
        window.perform(.load)
        check(window.transitions["idle"] == .checking && window.unloadRequest == nil, "While oMLX is asked, the model is marked and nothing is shown")
        window.perform(.resume)
        fake.asking.withLock { $0 = false }
        await window.settled()
        check(window.screen == .chats && window.unloadRequest == nil && window.transitions.isEmpty && calls().last == "load idle"
              && window.notice == "idle is still loaded: oMLX may be answering a request. Choose Unload again to decide.",
              "A question whose screen has gone is not raised over another: the model stays, and a line says why")
        _ = window.key(escape)
        check(window.screen == .projects, "And the keys of that screen still work")
        let second = temp.appendingPathComponent("Memory two")
        try fm.createDirectory(at: second, withIntermediateDirectories: false)
        window.open([folder, second])
        await window.settled()
        let here = window.projects.first { $0.path == folder.path }!, there = window.projects.first { $0.path.hasSuffix("Memory two") }!
        fake.asking.withLock { $0 = true }
        window.perform(.load)
        window.select(there)
        fake.asking.withLock { $0 = false }
        await window.settled()
        check(window.path == there.path && window.unloadRequest == nil && window.transitions.isEmpty && calls().last == "load idle"
              && window.notice.hasPrefix("idle is still loaded"), "The same when another project was selected meanwhile")
        window.select(here)
        fake.active.withLock { $0 = 0 }
        fake.asking.withLock { $0 = true }
        window.perform(.load)
        window.show(.models)
        fake.asking.withLock { $0 = false }
        await window.settled()
        check(calls().last == "unload idle" && window.chosen?.loaded == false && window.screen == .models && window.notice.isEmpty,
              "With nothing in flight there is no question, and the unload goes ahead wherever the window is by then")
        window.show(.projects)
        fake.active.withLock { $0 = 2 }
        window.perform(.load)
        await window.settled()
        fake.active.withLock { $0 = nil }
        window.perform(.load)
        await window.settled()
        check(window.unloadRequest?.id == "idle" && window.unloadRequest?.active == nil
              && window.unloadRequest?.message.contains("did not say") == true, "No answer about requests is not taken for none")
        check(UnloadRequest(id: "x", active: 1).message.contains("a request right now")
              && UnloadRequest(id: "x", active: 1, shared: true).message
                  == "oMLX is answering a request right now. If it is for this model, unloading stops that reply, which can cut off a reply another app is waiting for."
              && UnloadRequest(id: "x", active: nil, shared: true).message.contains("did not say whether it is answering a request. If one is for this model"),
              "One request is called one request, and with several models loaded it may be another's")
        check(UnloadRequest(id: "x", active: 1, chats: ["Codex"]).message.hasSuffix("stops any reply in progress, which can cut off a reply in your Codex chat.")
              && UnloadRequest(id: "x", active: 1, chats: ["Codex", "OpenCode", "Codex"]).message.hasSuffix("a reply in your Codex and OpenCode chats.")
              && UnloadRequest(id: "x", active: 1, chats: ["Pi", "Pi"]).message.hasSuffix("a reply in your Pi chats."),
              "The question names the harnesses of the running chats on that model, or else another app")
        window.show(.models)
        check(window.unloadRequest == nil && window.transitions.isEmpty && window.chosen?.loaded == true && calls().last == "load idle",
              "A question that loses its window is withdrawn")
        window.show(.projects)

        // 202: oMLX stops the replies first. The row says Unloading until the model has gone.
        fake.active.withLock { $0 = 0 }
        fake.script.withLock { $0 = [.pending] }
        fake.leaving.withLock { $0 = ("idle", 1) }
        window.perform(.load)
        try await Task.sleep(for: .milliseconds(250))
        check(window.unloading(current("idle")) && current("idle").loaded && !window.canChange(current("idle")),
              "After a 202 the model is still there and on its way out")
        await window.settled()
        check(!current("idle").loaded && window.transitions.isEmpty && window.notice.isEmpty, "It is shown as gone when oMLX reports it gone")
        window.perform(.load)
        await window.settled()
        fake.script.withLock { $0 = [.failed("Model still loading: idle")] }
        window.perform(.load)
        await window.settled()
        check(window.notice == "Model still loading: idle" && window.chosen?.loaded == true && window.transitions.isEmpty,
              "An unload that is refused says why and leaves the model loaded")

        // A load that began elsewhere: in oMLX's own window, or with the first prompt of a chat.
        set(model("warming"))
        await window.refresh()
        check(window.loading(current("warming")) && window.progress(current("warming"), at: now) == "Loading… about 10 s left"
              && window.progress(current("warming"), at: now.addingTimeInterval(25)) == "Loading… longer than usual",
              "A load started elsewhere shows the same line, counted from when oMLX began it")
        var unseen = window.catalog
        let index = unseen.models.firstIndex { $0.id == "huge" }!
        unseen.models[index].loading = true
        window.apply(unseen)
        check(window.loading(current("huge")) && window.progress(current("huge"), at: Date().addingTimeInterval(100)) == "Loading… about 50 s left",
              "Without a start time from oMLX, a load counts from when the window first saw it")
        check(PickerState.progress(elapsed: 0, usual: nil) == "Loading…" && PickerState.progress(elapsed: 5, usual: 0.4) == "Loading…"
              && PickerState.progress(elapsed: 0, usual: 37.5) == "Loading… about 40 s left"
              && PickerState.progress(elapsed: 3, usual: 60) == "Loading… about 1 min left"
              && PickerState.progress(elapsed: 0, usual: 200) == "Loading… about 3 min left"
              && PickerState.progress(elapsed: 36, usual: 37.5) == "Loading… about 5 s left"
              && PickerState.progress(elapsed: 90, usual: 37.5) == "Loading… longer than usual",
              "The estimate is a time, rounded, and admits when it has run out. It is never a percentage")
        fake.catalog.withLock { $0.mark("warming", loaded: false) }
        await window.refresh()

        // Load Model in the menu, and L in the model list.
        window.perform(.load)
        await window.settled()
        check(calls().last == "unload idle" && window.chosen?.loaded == false, "Load Model loads or unloads the selected project's model")
        window.show(.models)
        window.highlightedModel = "big"
        press("l")
        await window.settled()
        check(calls().last == "unload big" && window.screen == .models && !current("big").loaded, "In the model list, L acts on the highlighted model")
        let sent = calls().count
        window.modelSearching = true
        press("l")
        await window.settled()
        window.modelSearching = false
        check(calls().last == "unload big" && calls().count == sent, "L typed into the search loads nothing")
        window.show(.projects)
        window.apply(Catalog(state: .offline))
        check(!window.enabled(.load), "Without oMLX there is nothing to load")
        await window.refresh()
        window.saved[folder.path] = nil
        check(window.chosen == nil && !window.enabled(.load) && window.title(.load) == "Load Model", "Without a model the command is there, disabled")
    }

    /// "Start oMLX" runs oMLX's command-line tool. Here a stand-in is at the place the environment names.
    static func server(_ temp: URL) async throws {
        let note = temp.appendingPathComponent("omlx-cli-ran").path
        try "#!/bin/sh\n{ echo \"$@\"; /bin/pwd; test /dev/stdin -ef /dev/null && echo end; } > '\(note)'\n"
            .write(to: URL(fileURLWithPath: env["SHELLSTAR_OMLX_CLI"]!), atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: env["SHELLSTAR_OMLX_CLI"]!)
        let window = PickerState(store: Store(temp.appendingPathComponent("server-settings")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        window.startServer()
        window.startServer()
        check(window.starting, "Start oMLX says that it is starting")
        for _ in 0 ..< 400 where window.starting { try await Task.sleep(for: .milliseconds(10)) }
        check((try? String(contentsOfFile: note, encoding: .utf8)) == "start\n/\nend\n" && !window.starting,
              "It runs oMLX's own tool once, in no project's folder, with nothing for it to read from the app's input")
    }

    // MARK: Git

    static func repositories(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("Git")
        func write(_ text: String, _ path: String) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func at(_ path: String) -> Repository? { Git.repository(root.appendingPathComponent(path).path) }
        try fm.createDirectory(at: root.appendingPathComponent("plain/deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("repo/src/deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("empty/.git"), withIntermediateDirectories: true)
        try write("ref: refs/heads/main\n", "repo/.git/HEAD")
        try write("ref: refs/heads/feature/login\n", "slash/.git/HEAD")
        try write("8f3b2a91c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9\n", "detached/.git/HEAD")
        try write("ref: refs/heads/topic\n", "repo/.git/worktrees/tree/HEAD")
        try write("gitdir: \(root.path)/repo/.git/worktrees/tree\n", "tree/.git")
        try write("ref: refs/heads/vendored\n", "repo/.git/modules/lib/HEAD")
        try write("gitdir: ../.git/modules/lib\n", "repo/lib/.git")
        try write("not a head\n", "garbage/.git/HEAD")
        try write("nothing useful\n", "stray/.git")
        try write("ref: refs/heads/.invalid\n", "reftable/.git/HEAD")
        check(at("plain") == nil && at("plain/deep") == nil && at("missing") == nil, "A folder that is not in a repository shows nothing")
        check(at("repo") == Repository(branch: "main") && at("repo/src/deep") == Repository(branch: "main"),
              "The branch is read from .git/HEAD, also for a folder inside the repository")
        check(at("slash")?.branch == "feature/login", "A branch name keeps its slashes")
        check(at("detached") == Repository(branch: "8f3b2a9", detached: true), "A detached HEAD is shown as a short hash")
        check(at("tree")?.branch == "topic", "A worktree's .git file leads to its own HEAD")
        check(at("repo/lib")?.branch == "vendored", "So does a submodule's, by a relative path")
        check(at("garbage") == nil && at("stray") == nil && at("reftable") == nil && at("empty") == nil,
              "What cannot be read as a branch shows nothing")
        check(Git.head("ref: refs/heads/main") == Repository(branch: "main") && Git.head("ref:refs/tags/v1")?.branch == "refs/tags/v1"
              && Git.head(String(repeating: "a", count: 64))?.detached == true && Git.head("abc123") == nil && Git.head("") == nil,
              "HEAD is a branch, another ref, or a full hash, and anything else is not trusted")
        check(Repository(branch: "main").summary == "main" && Repository(branch: "main", changes: 0).summary == "main · no changes"
              && Repository(branch: "main", changes: 1).summary == "main · 1 change"
              && Repository(branch: "main", changes: 12).summary == "main · 12 changes",
              "The line names the branch and counts the changes, which are not all files: a new folder is one")

        // Finding git without running the stand-in that offers to install the developer tools.
        func script(_ name: String, _ body: String) throws -> String {
            try write("#!/bin/sh\n" + body + "\n", "bin/" + name)
            let path = root.appendingPathComponent("bin/" + name).path
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            return path
        }
        try write("notes", "bin/notes")
        let notes = root.appendingPathComponent("bin/notes").path, link = root.appendingPathComponent("bin/link").path
        try fm.createSymbolicLink(atPath: link, withDestinationPath: "/usr/bin/git")
        let record = root.appendingPathComponent("bin/arguments").path
        let three = try script("three", "{ printf '%s\\n' \"$@\"; env | grep '^GIT_' | sort; test /dev/stdin -ef /dev/null && echo end; }"
                               + " > '\(record)'\nprintf ' M a.swift\\n?? b.swift\\nR  c -> d\\n'")
        check(!Git.candidates.contains("/usr/bin/git") && Git.candidates.allSatisfy { $0.hasPrefix("/") && $0.hasSuffix("/bin/git") }
              && Git.candidates.contains("/Library/Developer/CommandLineTools/usr/bin/git") && Git.candidates.contains("/opt/homebrew/bin/git"),
              "/usr/bin/git is never asked: the Command Line Tools, Xcode and Homebrew are looked in directly")
        check(Git.tool(among: [root.path + "/bin/absent", notes, link, three, "/bin/sh"]) == three
              && Git.tool(among: [notes, link]) == nil && Git.tool(among: []) == nil,
              "The first real executable is taken, and a link back to /usr/bin/git is not one")
        let repo = root.appendingPathComponent("repo").path
        func recorded() -> [String] {
            defer { try? fm.removeItem(atPath: record) }
            return (try? String(contentsOfFile: record, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        }
        let question = ["--git-dir=\(repo)/.git", "--work-tree=\(repo)", "-c", "core.fsmonitor=false", "-c", "core.attributesFile=/dev/null",
                        "--no-optional-locks", "--attr-source=4b825dc642cb6eb9a060e54bf8d69288fbee4904",
                        "status", "--porcelain", "--untracked-files=all", "--ignore-submodules=dirty", "--", "."]
        var counted = await Git.changes(repo + "/src/deep", tool: three)
        check(counted == 3 && Array(recorded().prefix(question.count + 2)) == ["-C", repo + "/src/deep"] + question,
              "Changes are the lines of git status, asked for this folder, with the repository's own helper programs switched off")
        counted = await Git.changes(repo, tool: three)
        check(counted == 3 && Array(recorded().dropFirst(question.count + 2)) == ["GIT_NO_LAZY_FETCH=1", "GIT_TERMINAL_PROMPT=0", "end"]
              && env["GIT_AUTHOR_NAME"] == "Leftover",
              "git gets none of the app's own GIT_ variables, no fetching, no prompt, and nothing to read")
        let tree = root.appendingPathComponent("tree").path
        check(Git.question(tree)?.prefix(4) == ["-C", tree, "--git-dir=\(repo)/.git/worktrees/tree", "--work-tree=\(tree)"]
              && Git.question(root.path + "/plain") == nil && Git.question(root.path + "/stray") == nil,
              "git is told which repository to read, and is not asked where there is none")
        // A repository that belongs to someone else. git refuses those when it finds them itself.
        counted = await Git.changes(repo, tool: three, user: geteuid() + 1)
        check(counted == nil && recorded().isEmpty && Git.question(repo, user: geteuid() + 1) == nil,
              "A repository owned by another user is not handed to git")
        // Attributes that make git store other bytes than the file holds. Without them such a file reads as changed.
        check(["*.psd filter=lfs diff=lfs merge=lfs -text", "*.bat text eol=crlf", "*.c ident", "*.txt working-tree-encoding=UTF-16",
               "# note\n\n[attr]big filter=lfs\n*.bin big", "a\tfilter=crypt"].allSatisfy(Git.converts)
              && !["", "* text=auto", "*.sh text eol=lf", "*.png binary", "# *.psd filter=lfs", "filter=lfs", "ident -text",
                   "*.md diff=markdown merge=union", "*.x -filter !ident"].contains(where: Git.converts),
              "Attributes that convert a file are told from those that only describe it")
        let lfs = root.appendingPathComponent("lfs")
        try write("ref: refs/heads/main\n", "lfs/.git/HEAD")
        try write("* text=auto\n", "lfs/.gitattributes")
        counted = await Git.changes(lfs.path + "/src", tool: three)
        check(counted == 3 && !recorded().isEmpty, "A repository that only marks its text files is counted")
        try write("* text=auto\n*.psd filter=lfs diff=lfs merge=lfs -text\n", "lfs/.gitattributes")
        counted = await Git.changes(lfs.path + "/src", tool: three)
        check(counted == nil && recorded().isEmpty && Git.repository(lfs.path + "/src") == Repository(branch: "main"),
              "One that converts files shows its branch without a count, because the count would be wrong")
        let clean = try script("clean", "exit 0"), failing = try script("failing", "echo ' M a.swift'; exit 128")
        let many = try script("many", "yes ' M Sources/a-file-with-a-rather-long-name.swift' | head -n 40000")
        let slow = try script("slow", "exec sleep 30")
        var counts = [await Git.changes(repo, tool: clean), await Git.changes(repo, tool: failing), await Git.changes(repo, tool: many)]
        check(counts == [0, nil, 40000], "No lines is no changes, a refusal is no answer, and a long list is counted whole")
        counts = [await Git.changes(repo, tool: nil), await Git.changes(repo, tool: root.path + "/bin/absent")]
        check(counts == [nil, nil], "Without git there is no count")
        let clock = ContinuousClock()
        var start = clock.now
        let late = await Git.changes(repo, tool: slow, patience: .milliseconds(300))
        check(late == nil && clock.now - start < .seconds(3), "A git that takes too long is stopped")
        let abandoned = Task { await Git.changes(repo, tool: slow, patience: .seconds(20)) }
        try await Task.sleep(for: .milliseconds(150))
        start = clock.now
        abandoned.cancel()
        check(await abandoned.value == nil && clock.now - start < .seconds(3), "So is one whose project is no longer on show")
        if let real = Git.tool() {
            // git as the person would run it, without the app's switches, and with settings of its own
            // so that the owner's stay out of it.
            func git(_ folder: URL, lazy: Bool = false, _ arguments: String...) -> Bool {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: real)
                task.arguments = ["-C", folder.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                                  "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=trunk", "-c", "protocol.file.allow=always"] + arguments
                task.environment = ["HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "PATH": "/usr/bin:/bin",
                                    "GIT_NO_LAZY_FETCH": lazy ? "0" : "1"]
                task.standardInput = FileHandle.nullDevice
                task.standardOutput = FileHandle.nullDevice
                task.standardError = FileHandle.nullDevice
                do { try task.run() } catch { return false }
                task.waitUntilExit()
                return task.terminationStatus == 0
            }
            /// A repository with three committed files.
            func repository(_ name: String) throws -> URL {
                let made = root.appendingPathComponent(name)
                try fm.createDirectory(at: made.appendingPathComponent("docs"), withIntermediateDirectories: true)
                for name in ["a.txt", "b.txt", "docs/c.txt"] { try "x".write(to: made.appendingPathComponent(name), atomically: true, encoding: .utf8) }
                guard git(made, "init", "-q"), git(made, "add", "."), git(made, "commit", "-q", "-m", "one") else { fatalError("FAILED: git \(name)") }
                return made
            }
            let made = root.appendingPathComponent("made")
            try fm.createDirectory(at: made.appendingPathComponent("docs"), withIntermediateDirectories: true)
            for name in ["a.txt", "b.txt", "docs/c.txt"] { try "x".write(to: made.appendingPathComponent(name), atomically: true, encoding: .utf8) }
            check(git(made, "init", "-q") && Git.repository(made.path) == Repository(branch: "trunk")
                  && Git.repository(made.path + "/docs") == Repository(branch: "trunk"), "A repository made by the git on this Mac is read the same way")
            counts = [await Git.changes(made.path), await Git.changes(made.path + "/docs")]
            check(counts == [3, 1], "That git counts two new files and a new folder, and inside the folder only what is there")

            // A repository can name programs for git to run. Counting the changes of a folder that was just
            // dropped on the window must run none of them. Each case first shows that a plain `git status` does.
            let marker = root.appendingPathComponent("bin/ran").path
            // A filter copies what it is given. The other programs are only noted.
            let probe = "'" + (try script("probe", "echo ran >> '\(marker)'\ncat")) + "'"
            let once = "'" + (try script("once", "echo ran >> '\(marker)'")) + "'"
            func runs(_ action: () async -> Void) async -> Bool {
                try? fm.removeItem(atPath: marker)
                await action()
                return fm.fileExists(atPath: marker)
            }
            /// What the app counts there, whether that ran the program, and whether a plain `git status` runs it.
            func tried(_ folder: URL, lazy: Bool = false) async -> [String] {
                let plain = await runs { _ = git(folder, lazy: lazy, "status", "--porcelain") }
                var count: Int?
                let ours = await runs { count = await Git.changes(folder.path) }
                return [plain ? "plain git runs it" : "plain git does not run it", ours ? "the app runs it" : "the app does not",
                        count.map { "\($0) counted" } ?? "no count"]
            }
            func safe(_ count: String) -> [String] { ["plain git runs it", "the app does not", count] }
            /// The same size as before, so that only the contents can tell git the file has changed.
            func change(_ file: URL) throws { try "y".write(to: file, atomically: true, encoding: .utf8) }

            // A file watcher in the config, and a filter chosen by attributes in a folder below the top.
            var case1 = try repository("watched")
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent("docs/.gitattributes"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "core.fsmonitor", probe)
            check(await tried(case1) == safe("1 counted"), "A file watcher named in the repository's config is not run")
            _ = git(case1, "config", "--unset", "core.fsmonitor")
            try "[core]\n\tfsmonitor = \(probe)\n".write(to: case1.appendingPathComponent(".git/more"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "include.path", "more")
            check(await tried(case1) == safe("1 counted"), "Nor one named in a file that the config includes")
            _ = git(case1, "config", "--unset", "include.path")
            _ = git(case1, "config", "filter.probe.clean", probe)
            try change(case1.appendingPathComponent("docs/c.txt"))
            check(await tried(case1) == safe("2 counted"), "Nor is a filter that a .gitattributes inside the folder chooses")
            // The same filter, chosen where git has no switch for it.
            case1 = try repository("private")
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent(".git/info/attributes"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "filter.probe.clean", probe)
            try change(case1.appendingPathComponent("a.txt"))
            check(await tried(case1) == safe("no count") && Git.question(case1.path) == nil && Git.repository(case1.path)?.branch == "trunk",
                  "With attributes in the repository's own info folder git is not started at all, and the branch is still shown")
            try "".write(to: case1.appendingPathComponent(".git/info/attributes"), atomically: true, encoding: .utf8)
            counts = [await Git.changes(case1.path)]
            check(counts == [1], "An empty file there is no reason to hold back")
            // A linked worktree shares that file with the repository it comes from.
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent(".git/info/attributes"), atomically: true, encoding: .utf8)
            let linked = root.appendingPathComponent("linked")
            _ = git(case1, "worktree", "add", "-q", linked.path, "-b", "side")
            try change(linked.appendingPathComponent("a.txt"))
            check(await tried(linked) == safe("no count") && Git.repository(linked.path)?.branch == "side",
                  "The same in a linked worktree, whose attributes are in the repository it shares")
            // The file that names the shared repository, read as git reads it: all of it but the line ends is the name.
            // Here the name ends in a Unicode line separator, and a folder without one has no attributes to find.
            let shared = root.appendingPathComponent("shared\u{2028}"), decoy = root.appendingPathComponent("shared")
            try fm.copyItem(at: case1.appendingPathComponent(".git"), to: shared)
            try fm.copyItem(at: shared, to: decoy)
            try fm.removeItem(at: decoy.appendingPathComponent("info/attributes"))
            let pointer = case1.appendingPathComponent(".git/worktrees/linked/commondir")
            try (shared.path + "\r\n").write(to: pointer, atomically: true, encoding: .utf8)
            check(await tried(linked) == safe("no count"), "The shared repository is the one git would take, to the letter")
            try (decoy.path + "\r\n").write(to: pointer, atomically: true, encoding: .utf8)
            counts = [await Git.changes(linked.path)]
            // Bytes that are not text are read as this mark. A folder that has the mark in its name is not where git would go.
            let marked = root.appendingPathComponent("shared\u{FFFD}")
            try fm.copyItem(at: decoy, to: marked)
            try (marked.path + "\n").write(to: pointer, atomically: true, encoding: .utf8)
            check(counts == [1] && Git.question(linked.path) == nil, "A name that may not be the one git reads is not followed")
            try "../..\n".write(to: pointer, atomically: true, encoding: .utf8)
            // The file that holds a person's own attributes, moved by the repository's config.
            case1 = try repository("moved")
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent(".git/chosen"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "core.attributesFile", case1.path + "/.git/chosen")
            _ = git(case1, "config", "filter.probe.clean", probe)
            try change(case1.appendingPathComponent("a.txt"))
            check(await tried(case1) == safe("1 counted"), "An attributes file that the repository's config names is not read")
            // A submodule has a repository of its own, with its own attributes and filters.
            let outer = try repository("outer"), library = try repository("library")
            _ = git(outer, "submodule", "--quiet", "add", library.path, "lib")
            _ = git(outer, "commit", "-q", "-m", "two")
            let inner = outer.appendingPathComponent(".git/modules/lib")
            try "*.txt filter=probe\n".write(to: inner.appendingPathComponent("info/attributes"), atomically: true, encoding: .utf8)
            _ = git(outer.appendingPathComponent("lib"), "config", "filter.probe.clean", probe)
            try change(outer.appendingPathComponent("lib/a.txt"))
            check(await tried(outer) == safe("0 counted"), "git is not sent into a submodule, where that repository's settings would apply")
            check(await tried(outer.appendingPathComponent("lib")) == safe("no count"), "Asked for the submodule itself, its attributes hold git back")
            _ = git(outer.appendingPathComponent("lib"), "commit", "-q", "--allow-empty", "-m", "three")
            counts = [await Git.changes(outer.path)]
            check(counts == [1], "A submodule that is at another commit still counts as one change")

            // A hook runs when git writes down what it found. Nothing is written here.
            case1 = try repository("hooked")
            try "#!/bin/sh\necho ran >> '\(marker)'\n".write(to: case1.appendingPathComponent(".git/hooks/post-index-change"), atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: case1.path + "/.git/hooks/post-index-change")
            // A new date and the old contents: git reads the file, finds it unchanged and wants to note the date.
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400)], ofItemAtPath: case1.path + "/a.txt")
            // The app first. It leaves the note unwritten, so the plain git after it still has it to write.
            var hooked: Int?
            let quiet = await runs { hooked = await Git.changes(case1.path) }
            let plain = await runs { _ = git(case1, "status", "--porcelain") }
            check(!quiet && hooked == 0 && plain, "A hook that a plain git status sets off is not run by the count")

            // A clone that left the files' contents behind fetches them when it needs them, through the
            // program its config names. Comparing a renamed file needs them.
            let source = root.appendingPathComponent("source"), partial = root.appendingPathComponent("partial")
            try fm.createDirectory(at: source, withIntermediateDirectories: false)
            let lines = (1 ... 200).map { "line \($0)" }.joined(separator: "\n")
            try lines.write(to: source.appendingPathComponent("long.txt"), atomically: true, encoding: .utf8)
            var prepared = git(source, "init", "-q") && git(source, "add", ".") && git(source, "commit", "-q", "-m", "one")
                && git(source, "config", "uploadpack.allowFilter", "true")
                && git(root, lazy: true, "clone", "-q", "--no-checkout", "--filter=blob:none", "file://" + source.path, partial.path)
                && git(partial, "read-tree", "HEAD") && git(partial, "rm", "-q", "--cached", "long.txt")
            try (lines + "\nand one more").write(to: partial.appendingPathComponent("renamed.txt"), atomically: true, encoding: .utf8)
            prepared = prepared && git(partial, "add", "renamed.txt") && git(partial, "config", "remote.origin.uploadpack", once)
            let fetching = await tried(partial, lazy: true)
            check(prepared && fetching == safe("no count"),
                  "A clone without its files' contents does not fetch them through the program its config names")

            // git is told which repository to read. Left to search, it can find another one than the app looked at.
            case1 = try repository("around")
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent(".git/info/attributes"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "filter.probe.clean", probe)
            // A folder inside with a `.git` that has a HEAD and nothing else. The app reads a branch there, git walks on up.
            try write("ref: refs/heads/decoy\n", "around/docs/.git/HEAD")
            try change(case1.appendingPathComponent("docs/c.txt"))
            check(await tried(case1.appendingPathComponent("docs")) == safe("no count") && Git.repository(case1.path + "/docs")?.branch == "decoy",
                  "A .git that git itself would pass over does not send it to the repository above")
            // A link inside a harmless repository that leads to a folder of that one. git goes by where the link leads.
            let host = try repository("host")
            try fm.createDirectory(at: case1.appendingPathComponent("deep"), withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: host.appendingPathComponent("way"), withDestinationURL: case1.appendingPathComponent("deep"))
            check(await tried(host.appendingPathComponent("way")) == safe("1 counted") && Git.repository(host.path + "/way")?.branch == "trunk",
                  "Nor does a link in the path: the count is of the repository the folder is in")
            // A config that says the files are somewhere else.
            let other = root.appendingPathComponent("elsewhere")
            try fm.createDirectory(at: other, withIntermediateDirectories: false)
            for name in ["one", "two", "three"] { try "x".write(to: other.appendingPathComponent(name), atomically: true, encoding: .utf8) }
            _ = git(host, "config", "core.worktree", other.path)
            counts = [await Git.changes(host.path)]
            check(counts == [1], "A config that points at another folder does not get that folder counted")
        } else {
            print("SKIP  No git on this Mac: the count against a real repository was not checked")
        }

        // The window: the branch at once, the count when git has answered.
        let known = Shared<[String: (Repository?, Int?)]>([:])
        /// git that takes its time over one folder, and whether it has been asked.
        let held = Shared(""), waiting = Shared(false)
        var services = inert
        services.repository = { known.get()[$0]?.0 }
        services.changes = { path in
            while held.get() == path {
                waiting.set(true)
                try? await Task.sleep(for: .milliseconds(5))
            }
            return known.get()[path]?.1
        }
        let a = repo, b = root.appendingPathComponent("plain").path, c = root.appendingPathComponent("detached").path
        known.set([a: (Repository(branch: "main"), 3), c: (Repository(branch: "8f3b2a9", detached: true), nil)])
        let window = PickerState(store: Store(temp.appendingPathComponent("git-settings")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in Catalog(state: .offline) }, services: services)
        window.open([a, b, c].map { URL(fileURLWithPath: $0) })
        await window.settled()
        check(window.path == a && window.repository == Repository(branch: "main", changes: 3)
              && window.repository?.summary == "main · 3 changes", "The selected project shows its branch and its changes")
        window.select(Project(path: b))
        await window.settled()
        check(window.repository == nil, "A plain folder shows neither")
        window.select(Project(path: c))
        await window.settled()
        check(window.repository == Repository(branch: "8f3b2a9", detached: true) && window.repository?.summary == "8f3b2a9",
              "Without git, or when git does not answer, only the branch is shown")
        known.update { $0[a] = (Repository(branch: "main"), 5) }
        window.select(Project(path: a))
        check(window.repository == Repository(branch: "main", changes: 3), "Coming back to a project shows at once what was last known")
        await window.settled()
        check(window.repository?.changes == 5, "Then it shows what git says now")
        known.update { $0[a] = (Repository(branch: "release"), 0) }
        window.reload()
        await window.settled()
        check(window.repository?.summary == "release · no changes", "Reload reads the branch again")
        // git can take seconds over a large repository, and the selection does not wait for it.
        held.set(a)
        known.update { $0[a] = (Repository(branch: "release"), 9) }
        window.reload()
        for _ in 0 ..< 400 where !waiting.get() { try await Task.sleep(for: .milliseconds(5)) }
        window.select(Project(path: c))
        await window.settled()
        held.set("")
        try await Task.sleep(for: .milliseconds(80))
        check(waiting.get() && window.path == c && window.repository == Repository(branch: "8f3b2a9", detached: true),
              "A count that arrives after another project was selected is not shown for that one")
        window.select(Project(path: a))
        await window.settled()
        check(window.repository == Repository(branch: "release", changes: 9), "It is counted again when its project is selected")
        // A chat in the project changed a file while its details were shown. Selecting it again counts again.
        known.update { $0[a] = (Repository(branch: "release"), 10) }
        window.select(Project(path: a))
        await window.settled()
        check(window.repository?.changes == 10, "Selecting the project that is shown counts its changes again")
        known.update { $0[a] = nil }
        window.reload()
        await window.settled()
        check(window.repository == nil, "A repository that is gone is no longer shown")
    }
}
