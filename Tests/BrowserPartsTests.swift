import AppKit
import Foundation

// Pages made as applications are: a shell that stands still, and lists, panes and drawn controls in it. What an agent does there
// from end to end, against a real page of a loopback server that is never shown.
// SHELLSTAR_TEST_ONLY=browserparts runs these alone; "browser" has them too.
extension Tests {
    static func browserParts(_ temp: URL) async throws {
        try await partsPast(temp)
        try await partsScroll(temp)
        try await partsNames(temp)
        try await partsChoose(temp)
        try await partsDepends(temp)
        try await partsPlain(temp)
        try await partsEnd(temp)
        try await partsDates(temp)
        try await partsOpened(temp)
        try await partsCopies(temp)
        try await partsPorts(temp)
        try await partsManners(temp)
        try await partsMoves(temp)
        try await partsMisses(temp)
        try await partsSecrets(temp)
        try await partsSeveral(temp)
        try await partsKeeps(temp)
    }

    /// A shell with a list at the left and a main part, each of which scrolls by itself.
    private static func partsShell(_ rows: Int = 40) -> String {
        "<style>body{display:grid;grid-template-columns:200px 1fr;height:100vh;overflow:hidden}aside,main{overflow:auto}aside a{display:block;padding:10px}.row{height:60px}</style>"
            + "<aside id=a>" + (1 ... rows).map { "<a href='#s\($0)'>Section \($0)</a>" }.joined() + "</aside>"
            + "<main id=m><h1>Invoices</h1><button onclick=\"o.textContent='made a new one'\">New invoice</button><p id=o role=status></p>"
            + (1 ... rows).map { "<div class=row>Invoice \($0) <button onclick=\"o.textContent='opened \($0)'\">Open</button></div>" }.joined()
            + "<button onclick=\"o.textContent='loaded more'\">Load more</button><div style='position:absolute;left:-9999px'><button>For readers</button></div><div style='position:fixed;top:-80px;left:300px'><button>Hidden bar</button></div></main>"
    }

    /// What a part of the page has scrolled past is there still, for the list, for names and for what is looked for.
    static func partsPast(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/shell", title: "Shell", partsShell())
        let opened = await bench.open("/shell")
        check(opened.contains("… this part scrolls by itself: more below") && !opened.contains("draws only") && !opened.contains("For readers"),
              "The list says of a part that scrolls by itself that it has more, and leaves out what stands beside the page for good: \(opened.suffix(500))")
        // The last button is brought into view, and all before it goes above the part's edge.
        var reply = await bench.send(.click, BrowserArguments(ref: "Load more")).text
        check(reply.contains("loaded more") && !reply.contains("Gone:"), "A click far down in a part of the page takes nothing away from the page: \(reply)")
        reply = await bench.send(.click, BrowserArguments(ref: "New invoice")).text
        check(reply.contains("made a new one"), "What was scrolled past answers to its name: \(reply)")
        _ = await bench.send(.click, BrowserArguments(ref: "Load more"))
        reply = await bench.send(.click, BrowserArguments(ref: "Open Invoice 3")).text
        check(reply.contains("opened 3"), "And by what stands beside it: \(reply)")
        _ = await bench.send(.click, BrowserArguments(ref: "Load more"))
        reply = await bench.send(.find, BrowserArguments(text: "New invoice")).text
        check(reply.contains("button \"New invoice\"") && !reply.contains("text \""), "It is found as the button it is: \(reply)")
        let list = await bench.send(.snapshot).text
        check(list.contains("New invoice") && list.contains("Section 1\"") && list.contains("… this part scrolls by itself: more above") && !list.contains("For readers") && !list.contains("Hidden bar"),
              "And listed, with what the part has above now: \(list.suffix(400))")
    }

    /// A scroll in a part of the page goes by that part's size, says what moved, and is at an end only where it is.
    static func partsScroll(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/shell", title: "Shell", partsShell())
        // A list that draws only what is in view of it, 300 points high, in the middle of a page that stands still.
        bench.server.put("/long", title: "Long", "<style>body{height:100vh;overflow:hidden}#v{height:300px;overflow:auto;width:500px;margin:250px auto}#v button{position:absolute;height:28px;width:400px}</style><div id=v><div id=s style='position:relative;height:30000px'></div></div>"
            + "<script>const v=document.getElementById('v'),s=document.getElementById('s'),draw=()=>{const from=Math.floor(v.scrollTop/30);s.innerHTML='';for(let i=from;i<Math.min(1000,from+12);i++)s.insertAdjacentHTML('beforeend','<button style=\"top:'+i*30+'px\">Row '+(i+1)+'</button>')};v.onscroll=draw;draw()</script>")
        func top(_ id: String) async -> Double {
            let tab = bench.hub.tabs[bench.chat.id]!
            return ((try? await tab.evaluate("return document.getElementById('\(id)').scrollTop", in: .page)) as? NSNumber)?.doubleValue ?? -1
        }
        let opened = await bench.open("/long")
        check(opened.contains("… this part draws only what is in view: more below") && opened.contains("For more, use browser_scroll with a direction"),
              "A list that draws only what is in view says so, with the way to the rest: \(opened)")
        var reply = await bench.send(.scroll, BrowserArguments(direction: "down")).text
        check(await top("v") == 255 && reply.hasPrefix("Scrolled a part of the page down 1 screen, not the page itself. Now about 1% of the way, and there is more below.") && reply.contains("\"Row 12\""),
              "A screen of a part is what is in view of it, so no row is jumped over, and the reply says what moved: \(reply)")
        _ = await bench.open("/shell")
        reply = await bench.send(.scroll, BrowserArguments(ref: "Section 1", direction: "down")).text
        let left = await top("a"), right = await top("m")
        check(left > 400 && right == 0 && reply.contains("the part of the page that holds") && reply.contains("there is more below"),
              "With a ref and a direction the part that holds the element scrolls, and no other: \(left) \(right) \(reply)")
        reply = await bench.send(.scroll, BrowserArguments(ref: "Section 1")).text
        check(await top("a") < 40 && reply.contains("into view"), "A ref alone is brought into view as before: \(reply)")
        reply = await bench.send(.scroll, BrowserArguments(ref: "Section 1", direction: "up")).text
        check(reply.contains("is at its beginning already: there is nothing further up.") && !reply.contains("did not move"), "At its beginning it says so: \(reply)")
        reply = await bench.send(.scroll, BrowserArguments(ref: "Section 40", direction: "down")).text
        let far = await top("a")
        check(far > 500 && reply.contains("into view"), "An element out of view is brought into view first: \(far) \(reply)")
        for _ in 0 ..< 6 { reply = await bench.send(.scroll, BrowserArguments(direction: "down")).text }
        let end = await top("m")
        check(end > 1500 && (reply.contains("That is its end.") || reply.contains("is at its end already")), "The main part scrolls to its end, and only there is it said to be at it: \(end) \(reply)")
    }

    /// Controls as Radix, Headless UI and MUI draw them, a select of several, a file, and radio buttons under a legend and without.
    private static let partsControls = """
        <style>.pop{position:absolute;background:#fff;border:1px solid #999;width:200px}.pop div{padding:6px}</style>
        <label id=l1>Country</label> <button id=s1 type=button role=combobox aria-expanded=false aria-labelledby="l1 v1" aria-haspopup=listbox><span id=v1>Select…</span></button>
        <p><span id=l2>Plan</span> <span id=s2 role=combobox tabindex=0 aria-haspopup=listbox aria-expanded=false aria-labelledby="l2 s2">Free</span></p>
        <p>Team <button id=s3 type=button aria-haspopup=listbox aria-expanded=false aria-label=Team>Core</button></p>
        <p><label>First name <input name=first></label></p>
        <p><label>Tags <select multiple name=tags size=3><option>Red<option>Green<option>Blue</select></label></p>
        <p><label>Picture <input type=file></label></p>
        <fieldset><legend>Size</legend><label><input type=radio name=size value=s> Small</label> <label><input type=radio name=size value=l> Large</label></fieldset>
        <div><label><input type=radio name=pace value=1> Slow</label> <label><input type=radio name=pace value=2> Quick</label></div>
        <button id=save>Save</button><div id=note>Click this text</div><p id=o role=status></p>
        <script>const o=document.getElementById('o');function wire(id,opts,val,when){const s=document.getElementById(id);let p=null;
        const close=()=>{p.remove();p=null;s.setAttribute('aria-expanded',false)},open=()=>{if(p)return close();p=document.createElement('div');p.className='pop';p.setAttribute('role','listbox');
        opts.forEach(t=>{const d=document.createElement('div');d.setAttribute('role','option');d.textContent=t;d.onclick=()=>{(val||s).textContent=t;o.textContent=id+'='+t;close()};p.append(d)});document.body.append(p);s.setAttribute('aria-expanded',true)};s.addEventListener(when,open)}
        wire('s1',['Slovenia','Croatia','Italy'],document.getElementById('v1'),'click');wire('s2',['Free','Pro','Pro Plus'],null,'mousedown');wire('s3',['Core','Web'],null,'click');document.getElementById('note').onclick=()=>o.textContent='text clicked'</script>
        """

    /// What the list of the page shows under a name is never said not to be there.
    static func partsNames(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/controls", title: "Controls", partsControls)
        let opened = await bench.open("/controls")
        check(opened.contains("combobox \"Country\" = \"Select…\"") && opened.contains("combobox \"Plan\" = \"Free\"") && opened.contains("button \"Team\" = \"Core\""),
              "A drawn select has its label for its name, and what is chosen for its value: \(opened)")
        var reply = await bench.send(.fill, BrowserArguments(ref: "Tags", text: "Green"))
        check(reply.ok && reply.text.contains("Chose \"Green\""), "A select of several is filled by its name: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: "Picture", text: "a.png"))
        check(!reply.ok && reply.text.contains("chooses a file") && !reply.text.contains("Nothing on the page"), "A file field says what it is: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: "Save", text: "yes"))
        check(!reply.ok && reply.text.hasPrefix("\"Save\" is no field that can be filled. Click it with browser_click:") && reply.text.contains("button \"Save\""), "And a button that it is none: \(reply.text)")
        reply = await bench.send(.click, BrowserArguments(ref: "Click this text"))
        check(!reply.ok && reply.text.hasPrefix("\"Click this text\" is text on the page, not a control, so nothing was done."), "Text is said to be text: \(reply.text)")
        reply = await bench.send(.click, BrowserArguments(ref: AnswersBench.ref(reply.text, "text \"Click this text\" [")))
        check(reply.ok && reply.text.contains("text clicked"), "And is clicked by the ref that came with that: \(reply.text)")
    }

    /// A list that the page draws itself is filled like a select, alone and in a form, and so are radio buttons by their legend.
    static func partsChoose(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/controls", title: "Controls", partsControls)
        await bench.open("/controls")
        var reply = await bench.send(.fill, BrowserArguments(fields: [.init(name: "Country", value: "Slovenia"), .init(name: "Plan", value: "Pro"), .init(name: "Team", value: "Web"), .init(name: "First name", value: "Ada"), .init(name: "Size", value: "Large"), .init(name: "pace", value: "Quick")]))
        check(reply.ok && reply.text.hasPrefix("Filled 6 fields."), "A form with drawn selects and radio buttons is filled in one call: \(reply.text)")
        let list = await bench.send(.snapshot).text
        check(list.contains("\"Country\" = \"Slovenia\"") && list.contains("\"Plan\" = \"Pro\"") && list.contains("\"Team\" = \"Web\"") && list.contains("radio \"Large\"") && !list.contains("listbox \"Slovenia"), "Each has what it was given, and no list stays open: \(list)")
        check(list.components(separatedBy: "\n").filter { $0.contains("radio") && $0.contains("checked") }.count == 2, "One radio button of each group is on: \(list)")
        reply = await bench.send(.select, BrowserArguments(ref: "Country", value: "Italy"))
        check(reply.ok && reply.text.hasPrefix("Chose \"Italy\" in"), "The tool for selects takes one too: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: "Country", text: "Austria"))
        check(!reply.ok && reply.text.contains("has no option called \"Austria\", and its list is open now.") && reply.text.contains("\"Slovenia\", \"Croatia\", \"Italy\""), "An option it has not is answered with those it has: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: "Country", text: "Croatia"))
        check(reply.ok && reply.text.contains("\"Country\" = \"Croatia\""), "And chosen from the list that is open then: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: "Size", text: "Small"))
        check(reply.ok && reply.text.contains("radio \"Small\"") && !reply.text.contains("Gone:"), "Radio buttons filled alone: the one that is on now is told, and nothing is said to be gone: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: "Size", text: "Huge"))
        check(!reply.ok && reply.text.contains("Its options: \"Small\", \"Large\"."), "So are radio buttons: \(reply.text)")
    }

    /// A field that hangs on another is waited for, for a moment, and one that stays shut still ends the form.
    static func partsDepends(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/depends", title: "Depends", """
            <label>Country <select id=c><option>Choose…<option>Slovenia<option>Italy</select></label> <label>Region <select id=r disabled><option>Choose a country first</select></label>
            <label>City <select id=t><option>Choose…</select></label> <label>Code <input id=k disabled></label> <label>Note <input id=n></label>
            <script>const r=document.getElementById('r'),t=document.getElementById('t');document.getElementById('c').onchange=()=>setTimeout(()=>{r.disabled=false;r.innerHTML='<option>Choose…<option>Gorenjska'},400);
            r.onchange=()=>setTimeout(()=>{t.innerHTML='<option>Choose…<option>Kranj'},300)</script>
            """)
        await bench.open("/depends")
        var reply = await bench.send(.fill, BrowserArguments(fields: [.init(name: "Country", value: "Slovenia"), .init(name: "Region", value: "Gorenjska"), .init(name: "City", value: "Kranj"), .init(name: "Note", value: "by the lake")]))
        check(reply.ok && reply.text.hasPrefix("Filled 4 fields."), "A field that is ready only once another was filled is waited for: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(fields: [.init(name: "Country", value: "Italy"), .init(name: "Code", value: "1")]))
        check(!reply.ok && reply.text.hasPrefix("Filled: Country.") && reply.text.contains("is disabled"), "One that stays shut ends the form as before: \(reply.text)")
    }

    /// What the agent types is what stands in the page: no typographic quotes, dashes or dots. The person's setting is as it was.
    static func partsPlain(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/editor", title: "Editor", "<label>Slug <input id=s></label><div id=e contenteditable role=textbox aria-label=Body style='min-height:40px'></div>")
        await bench.open("/editor")
        let tab = bench.hub.tabs[bench.chat.id]!, names = PlainTyping.substitutions, before = names.map { PlainTyping.isOn($0, tab.webView) }
        check(!before.contains(nil), "WebKit has the three settings: \(before)")
        let words = "He said \"hi\" -- it's teh 1/2 ... \"end\"", json = "{\"name\": \"shop\", \"note\": \"it's -- fine\", \"list\": [\"a\", \"b\"], \"more\": \"beyond sixty characters\"}"
        for text in [words, json] {
            let reply = await bench.send(.fill, BrowserArguments(ref: "Body", text: text)).text
            let there = await engineValue(tab, "document.getElementById('e').textContent")
            check(there == text, "An editor gets the agent's text as it is: \(there) \(reply)")
        }
        _ = await bench.send(.type, BrowserArguments(ref: "Slug", text: "\"x\" -- y's ... "))
        let slug = await engineValue(tab, "document.getElementById('s').value")
        check(slug == "\"x\" -- y's ... ", "And so does a field that is typed into: \(slug)")
        check(names.map { PlainTyping.isOn($0, tab.webView) } == before, "Afterwards the person has them as before")
        // Two pages at once, one of which is done first.
        let other = BrowserTab(chat: UUID(), project: temp.path, store: .nonPersistent())
        PlainTyping.begin(tab.webView); PlainTyping.begin(other.webView); PlainTyping.end(tab.webView); PlainTyping.end(other.webView)
        check(names.map { PlainTyping.isOn($0, tab.webView) } == before, "Two agents that type at once leave them as they were too")
        other.close()
    }

    /// What is typed into a field goes to the end of the text that is there, not to where a click in its middle put the caret.
    static func partsEnd(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/end", title: "End", "<label>Name <input id=a value='Ana Novak from Ljubljana'></label><label>Email <input id=b type=email value='ana.novak@example'></label><label>Notes <textarea id=c>One line\nand another</textarea></label><div id=d contenteditable role=textbox aria-label=Body><p>Some words to begin with here</p></div>")
        await bench.open("/end")
        let tab = bench.hub.tabs[bench.chat.id]!
        for (name, id, text, whole) in [("Name", "a", " (new)", "Ana Novak from Ljubljana (new)"), ("Email", "b", ".test", "ana.novak@example.test"), ("Notes", "c", " more", "One line\nand another more"), ("Body", "d", ", and more", "Some words to begin with here, and more")] {
            _ = await bench.send(.type, BrowserArguments(ref: name, text: text))
            let there = await engineValue(tab, "(e => e.value ?? e.textContent)(document.getElementById('\(id)'))")
            check(there == whole, "Typing into \(name) goes on where its text ends: \(there)")
        }
    }

    /// A date as people write it is taken where it can mean one day, and else refused with the form the field wants.
    static func partsDates(_ temp: URL) async throws {
        for (kind, given, wanted) in [("date", "15.1.2027", "2027-01-15"), ("date", "3. 4. 2027", "2027-04-03"), ("date", "01/15/2027", "2027-01-15"), ("date", "15/01/2027", "2027-01-15"), ("date", "2027/1/5", "2027-01-05"),
                                      ("date", "2027-01-15T10:00", "2027-01-15"), ("time", "2:30 PM", "14:30"), ("time", "12:05 am", "00:05"), ("time", "9.15", "09:15"), ("time", "7pm", "19:00"),
                                      ("datetime-local", "15.1.2027 9:05", "2027-01-15T09:05"), ("month", "1/2027", "2027-01"),
                                      ("date", "Jan 15, 2027", "2027-01-15"), ("date", "January 5 2027", "2027-01-05"), ("date", "15 Sept. 2027", "2027-09-15"), ("date", "1st of March 2027", "2027-03-01"), ("date", "Tuesday, October 12, 2027", "2027-10-12"),
                                      ("datetime-local", "Jan 15, 2027 at 2:30 PM", "2027-01-15T14:30"), ("datetime-local", "2027-01-15 14:30", "2027-01-15T14:30"), ("datetime-local", "Oct 5, 2027, 9:05", "2027-10-05T09:05"), ("month", "Jan 2027", "2027-01")] {
            check(BrowserHub.fitted(kind, given) == wanted, "\(given) is \(wanted): \(BrowserHub.fitted(kind, given) ?? "-")")
        }
        for (kind, given) in [("date", "01/02/2027"), ("date", "2027-01-15"), ("date", "tomorrow"), ("date", "Ja 15, 2027"), ("date", "Moon 15, 2027"), ("datetime-local", "2027-01-15T14:30"), ("month", "2027-01"), ("time", "14:30"), ("time", "14:30 PM"), ("time", "7"), ("time", "25:00"), ("color", "red")] {
            check(BrowserHub.fitted(kind, given) == nil, "\(given) is left as it is")
        }
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/dates", title: "Dates", "<label>Delivery <input type=date></label><label>Hour <input type=time></label>")
        await bench.open("/dates")
        var reply = await bench.send(.fill, BrowserArguments(ref: "Delivery", text: "15.1.2027"))
        check(reply.ok && reply.text.hasPrefix("Took \"15.1.2027\" as 2027-01-15. Set "), "The reply says how a date was taken: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: "Delivery", text: "01/02/2027"))
        check(!reply.ok && reply.text.contains("is a date field and did not take \"01/02/2027\". Give it as a date such as 2026-12-14.") && !reply.text.contains("cannot do that"), "One that could be two days is refused in words that help: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: "Hour", text: "soon"))
        check(!reply.ok && reply.text.contains("Give it as a time such as 14:30."), "And so is what is no time: \(reply.text)")
    }

    /// A click that opens a tab brings the new tab's page in its reply.
    static func partsOpened(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/from", title: "From", "<a href='/new' target=_blank>Details</a> <button onclick=\"window.open('/new')\">Pop up</button> <a href='#x'>Stay</a>")
        bench.server.put("/new", .init(body: "<!doctype html><title>New</title><h1>New page</h1><label>Card number <input></label><p>" + (1 ... 12).map { "<a href='#\($0)'>Chapter \($0)</a> " }.joined(), delay: 0.4))
        await bench.open("/from")
        var reply = await bench.send(.click, BrowserArguments(ref: "Details")).text
        check(reply.contains("Your click opened t2") && reply.contains("t2 shows:") && reply.contains("textbox \"Card number\" [t2:e"), "A link to a new tab answers with the page there: \(reply)")
        reply = await bench.send(.fill, BrowserArguments(ref: AnswersBench.ref(reply, "Card number"), text: "42")).text
        check(reply.contains("Changes on the page") && !reply.contains("# New page"), "Which the agent knows from then on: \(reply)")
        reply = await bench.send(.click, BrowserArguments(ref: "Pop up", tab: "t1")).text
        check(reply.contains("t3 shows:") && reply.contains("[t3:e"), "So does a window that a script opens: \(reply)")
        reply = await bench.send(.click, BrowserArguments(ref: "Stay", tab: "t1")).text
        check(!reply.contains(" shows:"), "A click that opens none says nothing of tabs: \(reply)")
    }

    /// What a page copies at a click of the agent's comes to the agent, by each of the ways there are, and the clipboard is as it was.
    /// Only its count of changes is looked at, never what is on it.
    static func partsCopies(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/copy", title: "Copy", """
            <button id=a>Copy link</button> <button id=b>Copy code</button> <button id=c>Copy number</button> <button id=d>Copy old</button><p id=o role=status></p>
            <script>const o=document.getElementById('o'),on=(id,f)=>document.getElementById(id).onclick=f;
            on('a',()=>navigator.clipboard.writeText('https://shop.test/42').then(()=>o.textContent='Link copied',e=>o.textContent='Failed '+e));
            on('b',()=>navigator.clipboard.write([new ClipboardItem({'text/plain':new Blob(['let a = 1'],{type:'text/plain'})})]).then(()=>o.textContent='Code copied',e=>o.textContent='Failed '+e));
            on('d',()=>{const t=document.createElement('textarea');t.value='from a field';document.body.append(t);t.select();o.textContent=document.execCommand('copy')?'Old copied':'Old failed';t.remove()});
            document.addEventListener('copy',e=>{if(window.own){e.clipboardData.setData('text/plain',window.own);e.preventDefault()}});
            on('c',()=>{window.own='No. 7';o.textContent=document.execCommand('copy')?'Number copied':'Number failed';window.own=''})</script>
            """)
        await bench.open("/copy")
        let tab = bench.hub.tabs[bench.chat.id]!, before = NSPasteboard.general.changeCount
        guard await engineValue(tab, "!!navigator.clipboard") == "true" else { fatalError("FAILED: the page of a loopback server has a clipboard") }
        for (name, said, text) in [("Copy link", "Link copied", "https://shop.test/42"), ("Copy code", "Code copied", "let a = 1"), ("Copy old", "Old copied", "from a field"), ("Copy number", "Number copied", "No. 7")] {
            let reply = await bench.send(.click, BrowserArguments(ref: name)).text
            check(reply.contains(said) && reply.contains("The page copied this. The person's clipboard was left as it is:") && reply.contains("\n" + text + "\n"), "\(name): the page is content, and the agent reads what was copied: \(reply)")
        }
        check(NSPasteboard.general.changeCount == before, "Nothing of it is on the person's clipboard")
        let hidden = await engineValue(tab, "navigator.clipboard.writeText.name + document.execCommand.name + document.execCommand('selectAll')")
        check(hidden == "writeTextexecCommandtrue", "Every other command goes on as it did: \(hidden)")
    }

    /// A port that browsers keep shut is said to be shut, to the agent and to the person, and no empty page passes for one that opened.
    static func partsPorts(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/", title: "Home", "<a href='http://127.0.0.1:6666/'>Chat server</a> <a href='http://127.0.0.1:6000/' target=_blank>Shut port</a>")
        await bench.open("/")
        for address in ["http://localhost:6000", "localhost:6666", "http://127.0.0.1:10080/x"] {
            let reply = await bench.send(.open, BrowserArguments(url: address))
            check(!reply.ok && reply.text.contains("No browser opens a page at port") && !reply.text.contains("check that it runs"), "\(address) is said not to open: \(reply.text)")
        }
        check(bench.hub.tabs[bench.chat.id]?.url?.port == bench.server.port, "The page that was open stays")
        for (name, port) in [("Chat server", 6666), ("Shut port", 6000)] {
            let reply = await bench.send(.click, BrowserArguments(ref: name)).text
            check(reply.contains("The link was not opened: no browser opens a page at port \(port)") && !reply.contains("Nothing changed"), "A click on a link there says the same: \(reply)")
        }
        let entered = await bench.hub.enter("localhost:6000", in: bench.chat)
        check(!entered && bench.hub.tabProblems[bench.chat.id]?.contains("port 6000") == true, "The pane says so to the person: \(bench.hub.tabProblems[bench.chat.id] ?? "-")")
        check(BrowserTab.shutPort(URL(string: "http://localhost:3000")!) == nil && BrowserTab.shutPort(URL(string: "http://localhost")!) == nil, "Others open")
    }

    /// Pointing, a double click and a right click are ways of a click. No menu of the system's opens.
    static func partsManners(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/manners", title: "Manners", """
            <style>.row .act{display:none}.row:hover .act{display:inline}#tip{visibility:hidden}#t:hover+#tip{visibility:visible}</style>
            <div class=row><a href='#r'>Report</a> <button class=act onclick="o.textContent='archived'">Archive</button></div>
            <button id=t disabled>Send</button><span id=tip> Fill in the address first</span><button id=d>Title</button> <button id=c>File</button> <button id=n>Plain</button><p id=o role=status></p>
            <p oncontextmenu="event.preventDefault();m.hidden=false">File row</p><div id=m hidden style="position:absolute"><button onclick="m.hidden=true;o.textContent='deleted'">Delete file</button></div>
            <script>const o=document.getElementById('o'),g=i=>document.getElementById(i);let clicks=0;g('d').onclick=()=>clicks++;g('d').ondblclick=()=>o.textContent='renaming after '+clicks+' clicks';
            g('c').oncontextmenu=e=>{e.preventDefault();o.textContent='menu of the page'};g('n').oncontextmenu=()=>o.textContent='asked for a menu'</script>
            """)
        await bench.open("/manners")
        var reply = await bench.send(.click, BrowserArguments(ref: "Report", how: "hover")).text
        check(reply.contains("Pointed at: link \"Report\"") && reply.contains("+ button \"Archive\"") && !reply.contains("#r"), "Pointing shows what a page shows under the pointer, and presses nothing: \(reply)")
        reply = await bench.send(.click, BrowserArguments(ref: "Archive")).text
        check(reply.contains("archived"), "And that can be clicked then: \(reply)")
        reply = await bench.send(.click, BrowserArguments(ref: "Send", how: "hover")).text
        check(reply.contains("Fill in the address first"), "A disabled control can be pointed at: \(reply)")
        reply = await bench.send(.click, BrowserArguments(ref: "Title", how: "double")).text
        check(reply.contains("Double-clicked: button \"Title\"") && reply.contains("renaming after 2 clicks"), "A double click is two clicks and a double click: \(reply)")
        let clock = ContinuousClock(), begun = clock.now
        reply = await bench.send(.click, BrowserArguments(ref: "File", how: "right")).text
        check(reply.contains("Right-clicked: button \"File\"") && reply.contains("menu of the page") && !reply.contains("no menu of its own"), "A right click gets the page's own menu: \(reply)")
        reply = await bench.send(.click, BrowserArguments(ref: "Plain", how: "right")).text
        check(reply.contains("asked for a menu") && reply.contains("The page has no menu of its own there.") && clock.now - begun < .seconds(6), "Where there is none the reply says so, and the system's does not open: \(reply)")
        // A row of text is right-clicked by the ref that its refusal names.
        let row = AnswersBench.ref(await bench.send(.find, BrowserArguments(text: "File row")).text, "File row")
        reply = await bench.send(.click, BrowserArguments(ref: row, how: "right")).text
        check(reply.contains("+ button \"Delete file\"") && !reply.contains("no menu of its own"), "So does a row of text: \(reply)")
        reply = await bench.send(.click, BrowserArguments(ref: "Delete file")).text
        check(reply.contains("deleted"), "Whose items can be clicked: \(reply)")
        // A menu that opens with nothing in it ended the whole program now and then, and without a word: none may open.
        for round in 1 ... 12 {
            let again = await bench.send(.click, BrowserArguments(ref: "Plain", how: "right"))
            guard again.ok, again.text.contains("no menu of its own") else { check(false, "The \(round). right click is as the first: \(again.text)"); break }
        }
        let wrong = await bench.send(.click, BrowserArguments(ref: "Plain", how: "gently"))
        check(!wrong.ok && wrong.text.contains("how is double, right or hover"), "Another word is refused: \(wrong.text)")
        check(bench.steps.contains("Pointed at \"Report\"") && bench.steps.contains("Double-clicked \"Title\"") && bench.steps.contains("Right-clicked \"File\""), "The person reads each as what it was: \(bench.steps)")
    }

    /// A row that is taller under the pointer gives way when the pointer leaves it, and what is below moves up, between the
    /// press of a click and its release. The click goes after the element it is for.
    static func partsMoves(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/moves", title: "Moves", """
            <style>body{font:16px system-ui;margin:24px}button{font:inherit;padding:4px 10px}.row .edit{display:none}.row:hover .edit{display:inline}</style>
            <div class=row>Invoice 1 <button class=edit>Edit</button></div><p id=c>File row</p><p id=o role=status></p>
            <script>const c=document.getElementById('c'),o=document.getElementById('o');window.seen=[];c.onclick=e=>o.textContent='chosen '+e.detail;c.ondblclick=()=>o.textContent='renaming';
            c.oncontextmenu=e=>{e.preventDefault();o.textContent='menu of the page'};for(const t of ['mousedown','mouseup','click'])addEventListener(t,e=>seen.push(t+':'+(e.target.id||e.target.localName)),true)</script>
            """)
        await bench.open("/moves")
        guard let tab = bench.hub.tabs[bench.chat.id] else { return check(false, "The page is open") }
        func ref(_ words: String) async -> String { AnswersBench.ref(await bench.send(.find, BrowserArguments(text: words)).text, words) }
        let row = await ref("File row"), above = await ref("Invoice 1")
        for (how, wanted) in [(nil, "chosen 1"), ("right", "menu of the page"), ("double", "renaming")] as [(String?, String)] {
            _ = await bench.send(.click, BrowserArguments(ref: above, how: "hover"))
            let there = await engineValue(tab, "Math.round(c.getBoundingClientRect().top)")
            _ = await engineValue(tab, "(o.textContent = '', seen.length = 0)")
            let reply = await bench.send(.click, BrowserArguments(ref: row, how: how)).text
            let after = await engineValue(tab, "Math.round(c.getBoundingClientRect().top)"), seen = await engineValue(tab, "seen.join(' ')")
            check(reply.contains(wanted) && !reply.contains("no menu of its own") && there != after, "\(how ?? "A click") on a row that moved from \(there) to \(after) meets it: \(seen) \(reply)")
            if how == nil { check(seen == "mousedown:c mouseup:c click:c", "With one press and one release: \(seen)") }
        }
    }

    /// Moves the page as the pointer comes to its place, after the click was aimed.
    private final class Mover: BrowserPointer {
        var tab: BrowserTab?, script = "", move = "up()"
        /// Or at the last moment, when it is asked for the so-manieth time whether the agent may go on.
        var turns = 0, at = 1
        /// The page is at work with it as the press comes: nobody waits for it here.
        var aside = false
        func last(_ proceeds: @escaping @MainActor () async -> Bool) {
            tab?.proceeds = { [self] in
                turns += 1
                if turns == at, aside {
                    Task { _ = try? await tab?.evaluate(move, in: .page) }
                    try? await Task.sleep(for: .milliseconds(50))
                } else if turns == at { _ = try? await tab?.evaluate(move, in: .page) }
                return await proceeds()
            }
        }
        func glide(to point: CGPoint) async { if !script.isEmpty { _ = try? await tab?.evaluate(script, in: .page) } }
        func press() async {}
        func typing() {}
        func rest() {}
        func say(_ words: String?) {}
        func mark(_ box: CGRect?, corner: CGFloat?) {}
        var marked: CGRect? { nil }
        func follow(_ box: CGRect?) {}
        func hide() {}
    }
    /// What a person typed as a password is for no agent, whatever the page makes of its field.
    static func partsSecrets(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        let eyed = "<label>Password <input id=p type=password></label><button onclick=\"p.type = p.type === 'text' ? 'password' : 'text'\">Eye</button>"
        bench.server.put("/inner", title: "Inner", eyed)
        bench.server.put("/sign", title: "Sign in", """
            <label>Name <input id=n></label>\(eyed)<label>Pin <input id=m style="-webkit-text-security:disc"></label>
            <label>Again <span id=s><input name=again type=password></span></label><iframe id=f src="/inner" style="width:400px;height:80px"></iframe>
            <script>const type = (el, text) => { el.focus(); el.value = text; el.dispatchEvent(new Event('input', { bubbles: true, composed: true })) }</script>
            """)
        await bench.open("/sign")
        guard let tab = bench.hub.tabs[bench.chat.id] else { return check(false, "The page is open") }
        // As the person does it, before the agent has looked at the page again.
        _ = await engineValue(tab, """
            (type(n, 'ada'), type(p, 'hunter-1'), p.type = 'text', type(m, 'hunter-2'), type(s.firstChild, 'hunter-3'), s.innerHTML = '<input name=again value=hunter-3>',
             type(f.contentDocument.getElementById('p'), 'hunter-4'), f.contentDocument.getElementById('p').type = 'text', 0)
            """)
        let shown = await engineValue(tab, "[p.value, p.type, m.value, s.firstChild.value, f.contentDocument.getElementById('p').value].join()")
        check(shown == "hunter-1,text,hunter-2,hunter-3,hunter-4", "The page shows what was typed: \(shown)")
        let list = await bench.send(.snapshot, BrowserArguments(all: true)).text, text = await bench.send(.text).text
        check(list.contains("textbox \"Name\" = \"ada\"") && list.components(separatedBy: "= \"••••\"").count == 5 && !list.contains("hunter") && !text.contains("hunter"),
              "A password stays one once it is shown, and one that the page masks by its style is one too: \(list)")
        let reply = await bench.send(.fill, BrowserArguments(ref: "Pin", text: "4711"))
        check(reply.ok && !reply.text.contains("4711"), "The agent's own is not repeated there either: \(reply.text)")
        // Another page knows nothing of it.
        bench.server.put("/plain", title: "Plain", "<label>Word <input id=p value=open></label>")
        await bench.open("/plain")
        let next = await bench.send(.snapshot).text
        check(next.contains("textbox \"Word\" = \"open\""), "It ends with the page: \(next)")
    }

    /// No click is made twice, and none on what it was not for.
    static func partsMisses(_ temp: URL) async throws {
        // A second function of a name takes the place of the first without a word, and what called that one fails.
        let names = PageScripts.library.matches(of: /(?m)^ *function (\w+)\(/).map { String($0.1) }, twice = Set(names.filter { name in names.count { $0 == name } > 1 })
        check(names.count > 80 && twice.isEmpty, "No function of the page library is there twice: \(names.count) \(twice)")
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        // `up()` takes what stands above away, and Delete comes to where Edit was. The card around both takes clicks too.
        bench.server.put("/misses", title: "Misses", """
            <style>body{margin:0}#gap,button,input{height:40px;display:block;width:200px;box-sizing:border-box}</style><div id=gap></div><div id=card><button id=edit>Edit</button><button id=del>Delete</button></div><input id=name aria-label=Name><input id=town aria-label=Town><p id=o role=status></p>
            <script>const g=i=>document.getElementById(i),n={edit:0,del:0,card:0,downs:0,doubles:0};let on='';
            const up=()=>{g('gap').style.display='none'},reset=()=>{g('gap').style.display='';g('edit').style.display='';for(const k in n)n[k]=0;on=''};
            for(const i of ['edit','del','card'])g(i).onclick=()=>{n[i]++;g('o').textContent=i+' '+n[i];if(i==='edit'&&on==='after')up()};
            addEventListener('mousedown',e=>{n.downs++;if(e.target.id==='name'&&on==='up')up();if(e.target.id==='edit'){if(on==='up')up();if(on==='gone')g('edit').style.display='none';if(on==='act')g('o').textContent='acted at the press';
              if(on==='busy'){const t=Date.now();while(Date.now()-t<1500);}}});
            var opened=0;g('name').onclick=()=>opened++;g('edit').ondblclick=()=>n.doubles++;for(const i of ['edit','del'])g(i).oncontextmenu=e=>{e.preventDefault();g('o').textContent='menu of '+i};const said=()=>[n.edit,n.del,n.card,n.downs,n.doubles].join()</script>
            """)
        await bench.open("/misses")
        guard let tab = bench.hub.tabs[bench.chat.id] else { return check(false, "The page is open") }
        let mover = Mover(), proceeds = tab.proceeds
        mover.tab = tab
        func click(_ on: String, _ how: String? = nil, _ name: String = "Edit") async -> (BrowserReply, String) {
            _ = await engineValue(tab, "(reset(), on = '\(on)')")
            let reply = await bench.send(.click, BrowserArguments(ref: name, how: how))
            return (reply, await engineValue(tab, "said()"))
        }
        // Edit, Delete, the card, presses, double clicks.
        var (reply, said) = await click("")
        check(reply.ok && said == "1,0,1,1,0", "A click is one press and one click: \(said) \(reply.text)")
        (reply, said) = await click("up")
        check(reply.ok && said == "1,0,1,1,0", "A button that moves away under the press, so that another comes under the release, gets its click, and once, and the other none: \(said) \(reply.text)")
        (reply, said) = await click("up", "double")
        check(reply.ok && said == "2,0,2,2,1", "So it is with a double click: \(said) \(reply.text)")
        (reply, said) = await click("after", "double")
        check(reply.ok && said.hasPrefix("2,0,2,2"), "And with one whose first click moves the page: \(said) \(reply.text)")
        (reply, said) = await click("gone")
        check(reply.ok && said.hasPrefix("0,0,") && said.hasSuffix(",1,0"), "One that the page takes away at the press leaves none to what comes in its place: \(said) \(reply.text)")
        (reply, said) = await click("act")
        check(reply.ok && said == "1,0,1,1,0" && reply.text.contains("1"), "A page that acts at the press gets one: \(said) \(reply.text)")
        (reply, said) = await click("busy")
        check(reply.ok && said == "1,0,1,1,0", "So does one that is at work for long at the press: \(said) \(reply.text)")
        // The page moves while the pointer is on its way.
        tab.pointer = mover
        mover.script = "up()"
        (reply, said) = await click("")
        check(reply.ok && said == "1,0,1,1,0", "The element is gone after when it moved while the pointer was on its way: \(said) \(reply.text)")
        // And at the last moment, after it was looked for.
        mover.script = ""
        mover.last(proceeds)
        (reply, said) = await click("")
        check(!reply.ok && said == "0,0,0,1,0" && reply.text.contains(" was not clicked: the page moved as the pointer came to it. What the pointer met in its place was not clicked. If e")
              && reply.text.contains("The pointer met: button \"Delete\" ["), "A press that meets another button is let go beside both, and the reply says so: \(said) \(reply.text)")
        mover.turns = 0
        (reply, said) = await click("", "double")
        check(!reply.ok && said == "0,0,0,1,0" && reply.text.contains("was not double-clicked"), "Nor is it made a second time for a double click: \(said)")
        (mover.turns, mover.at) = (0, 2)
        (reply, said) = await click("", "right")
        check(!reply.ok && reply.text.contains("was not right-clicked") && reply.text.contains("The menu of something else may have been asked for."), "A right click that misses says what may have come of it: \(reply.text)")
        // The page is at work as the press comes, and moves before it sees it, as on a busy Mac: the button is let go only then.
        func work(_ time: Int, _ then: String = "up()") -> String { "(() => { const t = Date.now(); while (Date.now() - t < \(time)); \(then) })()" }
        (mover.turns, mover.at, mover.move, mover.aside) = (0, 1, work(900), true)
        (reply, said) = await click("")
        check(!reply.ok && said == "0,0,0,1,0" && reply.text.contains("was not clicked: the page moved") && reply.text.contains("button \"Delete\""),
              "A page that is at work at the press and has moved by then: nothing else is clicked, and the reply says so: \(said) \(reply.text)")
        (mover.turns, mover.move) = (0, work(900, ""))
        (reply, said) = await click("")
        check(reply.ok && said == "1,0,1,1,0" && !reply.text.contains("has not said"), "One that only was at work gets its click, and leaves no doubt: \(said) \(reply.text)")
        (mover.turns, mover.move) = (0, work(900))
        _ = await engineValue(tab, "(reset(), g('name').value = g('town').value = '', opened = 0)")
        reply = await bench.send(.fill, BrowserArguments(ref: "Name", text: "Ida"))
        let typed = await engineValue(tab, "[g('name').value, g('town').value].join('|')")
        check(reply.ok && typed == "Ida|", "Nor does another field get the text: \(typed) \(reply.text)")
        (mover.turns, mover.move) = (0, work(6500, ""))
        (reply, said) = await click("")
        check(reply.ok && reply.text.contains("has not said what it met") && reply.text.contains("See whether it did before another."), "Of one that says nothing for long nobody claims to know: \(reply.text)")
        for _ in 0 ..< 100 where said != "1,0,1,1,0" {
            try await Task.sleep(for: .milliseconds(50))
            said = await engineValue(tab, "said()")
        }
        check(said == "1,0,1,1,0", "It gets that click once it is through, and once: \(said)")
        _ = await engineValue(tab, "(opened = 0, g('name').value = '')")
        (mover.move, mover.aside) = ("up()", false)
        // A field takes nothing but the focus: it is gone after, so that no other gets its text.
        (mover.turns, mover.at) = (0, 1)
        _ = await engineValue(tab, "reset()")
        reply = await bench.send(.fill, BrowserArguments(ref: "Name", text: "Ada"))
        var name = await engineValue(tab, "[g('name').value, g('town').value, opened].join('|')")
        check(reply.ok && name == "Ada||1", "The text goes into the field it is for when the page moves, with one click there: \(name) \(reply.text)")
        // So it is when nothing but the page itself has come under the pointer.
        (mover.turns, mover.move) = (0, "g('name').style.top = '360px'")
        _ = await engineValue(tab, "(reset(), opened = 0, g('name').style.cssText = 'position:absolute;top:260px')")
        reply = await bench.send(.fill, BrowserArguments(ref: "Name", text: "Eve"))
        name = await engineValue(tab, "[g('name').value, g('town').value, opened, n.downs].join('|')")
        check(reply.ok && name == "Eve||1|2", "A field that leaves nothing under the pointer is gone after too, and clicked once: \(name) \(reply.text)")
        _ = await engineValue(tab, "(g('name').style.cssText = '', 0)")
        tab.proceeds = proceeds
        // One that gives way at the press has had it: a second would close what the first has opened.
        _ = await engineValue(tab, "(reset(), opened = 0, on = 'up', g('name').value = '')")
        reply = await bench.send(.fill, BrowserArguments(ref: "Name", text: "Bo"))
        name = await engineValue(tab, "[g('name').value, g('town').value, opened].join('|')")
        check(reply.ok && name == "Bo||1", "And one that moves at the press is clicked once: \(name) \(reply.text)")
        (reply, said) = await click("")
        check(reply.ok && said == "1,0,1,1,0" && !reply.text.contains("no menu of its own"), "The agent's next click meets it, and has nothing left of the one before: \(said) \(reply.text)")
        check(bench.steps.contains { $0.hasPrefix("Could not click") }, "The person's list has the others as not done: \(bench.steps.suffix(4))")

        // It is gone when the pointer is there: nothing is pressed, whatever stands in its place.
        mover.script = "g('edit').remove(); up()"
        let gone = await bench.send(.click, BrowserArguments(ref: "Edit"))
        said = await engineValue(tab, "said()")
        check(!gone.ok && said == "1,0,1,1,0" && gone.text.contains("Nothing was clicked."), "Where the element is gone nothing is pressed: \(said) \(gone.text)")

        // A page that draws its rows anew: the same control is known by its role, its name and its row, and no other takes its place.
        bench.server.put("/rows", title: "Rows", """
            <style>body{margin:0}li{height:40px;list-style:none}ul{margin:0;padding:0}</style><ul id=l></ul><p id=o></p>
            <script>let rows=['Ada','Bo','Cy'];const gone=[];const draw=()=>l.innerHTML=rows.map(r=>`<li>${r} <button onclick="gone.push('${r}')">Delete</button></li>`).join('');draw()</script>
            """)
        await bench.open("/rows")
        mover.script = "draw()"
        reply = await bench.send(.click, BrowserArguments(ref: "Delete Bo"))
        said = await engineValue(tab, "gone.join()")
        check(reply.ok && said == "Bo", "A button that was drawn anew while the pointer was on its way is clicked: \(said) \(reply.text)")
        // One that the page draws anew because of the click has had it.
        mover.script = ""
        _ = await engineValue(tab, "(l.onclick = () => draw())")
        reply = await bench.send(.click, BrowserArguments(ref: "Delete Bo"))
        said = await engineValue(tab, "(l.onclick = null, gone.splice(1).join())")
        check(reply.ok && said == "Bo" && !reply.text.contains("may not have reached"), "A page that draws itself anew at the click leaves no doubt: \(said) \(reply.text)")
        mover.script = "rows = ['Bo', 'Cy']; draw()"
        reply = await bench.send(.click, BrowserArguments(ref: "Delete Ada"))
        said = await engineValue(tab, "gone.join()")
        check(!reply.ok && said == "Bo" && reply.text.contains("Nothing was clicked. Look for it again"), "The next row's stays untouched when its own row is gone: \(said) \(reply.text)")
        // Again and again, also between a press and its release: each click has met it, or its reply says that it may not have.
        mover.script = ""
        _ = await engineValue(tab, "(gone.length = 0, window.timer = setInterval(draw, 150))")
        var met = 0, open = 0
        for _ in 0 ..< 6 {
            let before = await engineValue(tab, "gone.length")
            let one = await bench.send(.click, BrowserArguments(ref: "Delete Cy"))
            let after = await engineValue(tab, "gone.length")
            if before != after, one.ok { met += 1 } else if !one.ok || one.text.contains("may not have reached it") { open += 1 }
        }
        said = await engineValue(tab, "(clearInterval(timer), [...new Set(gone)].join())")
        check(met + open == 6 && met > 1 && said == "Cy", "Of six clicks on a page that never rests \(met) met it, and \(open) say that they may not have: \(said)")

        // A click that opens a link is looked after on its own page alone: the next one, which may be there at once, knows nothing of it.
        bench.server.put("/next", title: "Next", "<h1>Next page</h1><button onclick='document.title += 1'>Go</button>")
        bench.server.put("/go", title: "Go", "<a href='/next'>Plain</a> <a href='/next' onclick=\"location = '/next'; const t = Date.now(); while (Date.now() - t < 200);\">Slow</a>")
        var lost: [String] = []
        for round in 0 ..< 12 {
            await bench.open("/go")
            let one = await bench.send(.click, BrowserArguments(ref: round % 2 == 0 ? "Plain" : "Slow", how: round % 4 == 3 ? "double" : nil))
            if !one.ok || !one.text.contains("Next page") || one.text.contains("may not have") { lost.append(one.text) }
        }
        check(lost.isEmpty && tab.title == "Next", "Of twelve clicks that open a link none is said to have missed, and none is made on the next page: \(lost.count) \(tab.title) \(lost.first ?? "")")

        // The element is in a frame, and the press lands outside it. Refs of a second tab have its name.
        bench.server.put("/framed", title: "Framed", "<style>body{margin:0}iframe{border:0;height:60px;display:block}</style><div id=gap style='height:80px;display:none'><button style='width:300px;height:80px'>Above</button></div><iframe srcdoc=\"<body style='margin:0'><button style='width:300px;height:60px' onclick='parent.hits++'>Inside</button>\"></iframe><script>var hits = 0</script>")
        let framed = await bench.send(.tabs, BrowserArguments(url: bench.server.url("/framed").absoluteString, action: "new")).text
        guard let second = bench.hub.tabs[bench.chat.id], second !== tab else { return check(false, "A second tab is open: \(framed)") }
        let inside = AnswersBench.ref(framed, "Inside"), old = second.proceeds
        second.proceeds = { _ = try? await second.evaluate("document.getElementById('gap').style.display = ''", in: .page); return await old() }
        reply = await bench.send(.click, BrowserArguments(ref: inside))
        var hits = await engineValue(second, "String(hits)")
        check(!reply.ok && hits == "0" && reply.text.contains("The pointer met: button \"Above\" [t2:e"), "A press beside a frame is told of too, with a ref of its tab: \(hits) \(reply.text)")
        second.proceeds = old
        reply = await bench.send(.click, BrowserArguments(ref: inside))
        hits = await engineValue(second, "String(hits)")
        check(reply.ok && hits == "1", "A click in the frame is made as ever: \(hits) \(reply.text)")
    }

    /// A form's fields are looked at once more when all are filled: what a page took away again is said, and of a field with
    /// suggestions the one with the same text is chosen, if there is exactly one.
    static func partsKeeps(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        func field(_ id: String, _ label: String, roles: Bool = true) -> String {
            "<div><label>\(label) <input id=\(id)\(roles ? " role=combobox aria-expanded=false aria-controls=\(id)l" : "")></label><div id=\(id)l\(roles ? " role=listbox" : "") hidden></div></div>"
        }
        // Suggestions come a moment after the typing, and a field that is left keeps only what was chosen from them, as those of MUI do.
        let script = """
            const $ = id => document.getElementById(id), all = ['London', 'Londonderry', 'New London', 'Paris', 'Springfield', 'Springfield'];
            window.hits = 0;
            function wire(id, { roles = true, free = false, old = '' } = {}) {
              const i = $(id), l = $(id + 'l'); let ok = old, t; i.value = old;
              const show = on => { l.hidden = !on; if (roles) i.setAttribute('aria-expanded', String(on)) };
              i.addEventListener('input', () => { clearTimeout(t); t = setTimeout(() => {
                l.replaceChildren(...all.filter(c => i.value && c.toLowerCase().includes(i.value.toLowerCase())).map(c => {
                  const d = document.createElement('div'); d.textContent = c; if (roles) d.setAttribute('role', 'option'); else d.style.cursor = 'pointer';
                  d.addEventListener('mousedown', e => { e.preventDefault(); i.value = ok = c; hits++; show(false) }); return d }));
                show(l.children.length > 0) }, 120) });
              i.addEventListener('blur', () => { clearTimeout(t); setTimeout(() => { show(false); if (!free && i.value !== ok) i.value = ok = old }, roles ? 100 : 30) });
            }
            """
        // A plain field with a list under it, whose lines stay and are shown or not, and one for labels, which makes one of its text when it is left.
        let town = "<div><label>Town <input id=town></label><ul id=townl role=listbox hidden><li role=option>Kranj<li role=option>Kranjska Gora<li role=option>Celje</ul></div>"
        let labels = "<div><label>Labels <input id=labels></label><span id=made></span><ul id=labelsl role=listbox hidden><li role=option>blue<li role=option>light blue</ul></div>"
        let plainer = """
            function under(id, choose, left) {
              const i = $(id), l = $(id + 'l'); let t;
              i.addEventListener('input', () => { clearTimeout(t); t = setTimeout(() => {
                for (const o of l.children) o.hidden = !i.value || !o.textContent.toLowerCase().includes(i.value.toLowerCase());
                l.hidden = !Array.from(l.children).some(o => !o.hidden) }, 150) });
              for (const o of l.children) o.addEventListener('mousedown', e => { e.preventDefault(); hits++; l.hidden = true; choose(i, o.textContent) });
              i.addEventListener('blur', () => { clearTimeout(t); setTimeout(() => { l.hidden = true; left(i) }, 100) });
            }
            let town = '';
            under('town', (i, name) => i.value = town = name, i => { if (i.value !== town) i.value = town = '' });
            const label = (i, name) => { if (name) { const b = document.createElement('b'); b.textContent = name; $('made').append(b); i.value = '' } };
            under('labels', label, i => label(i, i.value));
            """
        bench.server.put("/trip", title: "Trip", field("city", "City") + field("from", "From") + field("plain", "Plain", roles: false) + "<button id=clear hidden>Clear</button>" + field("free", "Free")
            + "<div><label>Tags <input id=tags></label><span id=chips></span></div><div><label>Amount <input id=amount></label></div>"
            + "<div><label>Class <select id=class><option>Any<option>First</select></label> <label><input type=checkbox id=box> Meals</label></div>"
            + "<div><label>Note <input id=note></label> <label>Reset <input id=reset></label></div>" + field("to", "To") + town + labels + "<button id=send onclick=\"sent = 1\">Send</button><script>\(script)"
            + "wire('city'); wire('from', { old: 'Paris' }); $('plain').addEventListener('input', () => { $('clear').hidden = !$('plain').value });"
            + " wire('plain', { roles: false }); wire('free', { free: true }); wire('to'); \(plainer)"
            + "$('tags').addEventListener('blur', () => { if ($('tags').value) { const c = document.createElement('b'); c.textContent = $('tags').value; $('chips').append(c); $('tags').value = '' } });"
            + "$('amount').addEventListener('blur', () => { if ($('amount').value) $('amount').value = '12.50' });"
            + "$('reset').addEventListener('input', () => { $('class').selectedIndex = 0; $('box').checked = false })</script>")
        await bench.open("/trip")
        guard let tab = bench.hub.tabs[bench.chat.id] else { return check(false, "The page is open") }
        func holds(_ id: String) async -> String { await engineValue(tab, "document.getElementById('\(id)').value") }
        func fill(_ fields: [(String, String)]) async -> BrowserReply { await bench.send(.fill, BrowserArguments(fields: fields.map { .init(name: $0.0, value: $0.1) })) }

        var reply = await fill([("City", "London"), ("Note", "a")])
        var now = await holds("city")
        check(reply.ok && now == "London" && reply.text.hasPrefix("Filled 2 fields.") && reply.text.contains("Chose \"London\" from the suggestions of \"City\"."),
              "A field that keeps only a suggestion gets the one with the same text: \(now) \(reply.text)")
        reply = await fill([("City", "Lon"), ("Note", "b")])
        let note = await holds("note")
        check(!reply.ok && note == "b" && reply.text.hasPrefix("Filled 1 of 2 fields.") && reply.text.contains("\"City\" did not keep \"Lon\": the page wants one of its suggestions: \"London\", \"Londonderry\", \"New London\""),
              "With no such one the reply says that the field did not keep its text, and names them: \(reply.text)")
        check(reply.text.contains("option \"Londonderry\" [e"), "And they show in the page, to be clicked: \(reply.text)")
        var hits = await engineValue(tab, "String(hits)")
        reply = await fill([("City", "Springfield"), ("Note", "c")])
        var after = await engineValue(tab, "String(hits)")
        check(!reply.ok && after == hits && reply.text.contains("suggestions: \"Springfield\", \"Springfield\""), "Of two with the same text none is chosen: \(reply.text)")
        reply = await fill([("City", "Atlantis"), ("From", "Atlantis"), ("Note", "d")])
        check(!reply.ok && reply.text.hasPrefix("Filled 1 of 3 fields.") && reply.text.contains("\"City\" is empty again.") && reply.text.contains("\"From\" is back at \"Paris\"."),
              "Without suggestions the reply says what the fields hold: \(reply.text)")
        reply = await fill([("From", "London"), ("Plain", "London"), ("Free", "Anywhere"), ("Note", "e")])
        let from = await holds("from"), plain = await holds("plain"), free = await holds("free")
        check(reply.ok && from == "London" && plain == "London" && free == "Anywhere" && reply.text.hasPrefix("Filled 4 fields.") && !reply.text.contains("\n\"Free\"") && !reply.text.contains("of \"Free\""),
              "So it is with one that goes back to its old value, and with a list that says nothing of itself. One that takes any text is left alone: \(from), \(plain), \(free) \(reply.text)")

        // A page that sends as its field changes, or goes elsewhere then: nobody says that the form is not sent.
        for (path, then, words) in [("/saves", "fetch('/save', { method: 'POST', body: 'x' })", "The page has sent something meanwhile"), ("/goes", "location = '/save'", "The page went to another address meanwhile"),
                                    ("/asks", "fetch('/save')", "The form is not sent: click its button")] {
            bench.server.put("/save", title: "Saved", "<p>Saved")
            bench.server.put(path, title: "Sends", "<label>Name <input id=a></label><label>City <input id=b role=combobox aria-autocomplete=list aria-expanded=false></label><button>Send</button><script>b.onchange = () => { \(then) }</script>")
            await bench.open(path)
            let sent = await fill([("Name", "Ada"), ("City", "Bled")])
            check(sent.ok && sent.text.contains(words) && sent.text.contains("The form is not sent") == (path == "/asks"), "\(path), as its last field is left: \(sent.text)")
        }
        await bench.open("/trip")
        // The last field is left for a moment, to see what it keeps. The focus goes back to it, but not from where it is by then, and not while
        // the person is asked whether to take over.
        func focused() async -> String { await engineValue(tab, "document.activeElement.id || document.activeElement.localName") }
        reply = await fill([("Free", "Anywhere")])
        var place = await focused()
        check(reply.ok && place == "free", "The last field has the focus again: \(place) \(reply.text)")
        _ = await engineValue(tab, "($('note').focus(), $('free').addEventListener('blur', () => setTimeout(() => { left = 1; if (moves) $('note').focus() }, 60)), window.left = 0, window.moves = true)")
        reply = await fill([("Free", "Somewhere")])
        place = await focused()
        check(reply.ok && place == "note", "It isn't taken from a field that has it meanwhile: \(place) \(reply.text)")
        _ = await engineValue(tab, "(left = 0, moves = false)")
        if let record = bench.hub.groups[bench.chat.id]?.agentRecord {
            let asks = bench.hub.policy.askBeforeTakeOver
            bench.hub.policy.askBeforeTakeOver = true
            let going = Task { await fill([("Free", "Nowhere")]) }
            for _ in 0 ..< 600 {
                if await engineValue(tab, "String(left)") == "1" { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let held = bench.hub.holds(record, .button)
            reply = await going.value
            place = await focused()
            check(held && !reply.ok && place == "body", "Nor is it moved while the person is asked: \(held) \(place) \(reply.text)")
            bench.hub.answer(bench.chat.id, takingOver: false)
            bench.hub.policy.askBeforeTakeOver = asks
        }

        reply = await fill([("Plain", "Lon"), ("Note", "e")])
        check(!reply.ok && reply.text.contains("suggestions: \"London\", \"Londonderry\", \"New London\"\n"), "What else comes with the text, as a button that empties the field, is no suggestion: \(reply.text)")

        // The last one has the focus still, and would be emptied by the click on the form's button.
        reply = await fill([("Note", "f"), ("To", "London")])
        _ = await bench.send(.click, BrowserArguments(ref: "Send"))
        try await Task.sleep(for: .milliseconds(250))
        now = await holds("to")
        check(reply.ok && now == "London" && reply.text.contains("Chose \"London\" from the suggestions of \"To\"."), "The last field keeps it too, when the form's button is clicked: \(now) \(reply.text)")
        reply = await fill([("Note", "g"), ("To", "Lon")])
        check(!reply.ok && reply.text.hasPrefix("Filled 1 of 2 fields.") && reply.text.contains("\"To\" did not keep \"Lon\": the page wants one of its suggestions: \"London\", \"Londonderry\", \"New London\""),
              "And of one whose text is none of them the reply names them, as of any other field: \(reply.text)")

        // So it is with a field that says nothing of its suggestions, as the last of a form and filled alone.
        func alone(_ name: String, _ text: String) async -> BrowserReply { await bench.send(.fill, BrowserArguments(ref: name, text: text)) }
        func sent(_ id: String) async throws -> String {
            _ = await bench.send(.click, BrowserArguments(ref: "Send"))
            try await Task.sleep(for: .milliseconds(250))
            return await holds(id)
        }
        let wants = "\"Town\" did not keep \"Kran\": the page wants one of its suggestions: \"Kranj\", \"Kranjska Gora\""
        reply = await fill([("Note", "g"), ("Town", "Kranj")])
        now = try await sent("town")
        check(reply.ok && now == "Kranj" && reply.text.hasPrefix("Filled 2 fields.") && reply.text.contains("Chose \"Kranj\" from the suggestions of \"Town\"."), "A plain field with a list under it keeps its text as the last one: \(now) \(reply.text)")
        reply = await fill([("Note", "g"), ("Town", "Kran")])
        check(!reply.ok && reply.text.hasPrefix("Filled 1 of 2 fields.") && reply.text.contains(wants), "With no such suggestion it is an error: \(reply.text)")
        reply = await alone("Town", "Celje")
        now = try await sent("town")
        check(reply.ok && now == "Celje" && reply.text.contains("Chose \"Celje\" from the suggestions of \"Town\"."), "Filled alone it keeps its text too: \(now) \(reply.text)")
        reply = await alone("Town", "Kran")
        check(!reply.ok && reply.text.hasPrefix("The page did not keep what was typed") && reply.text.contains(wants) && reply.text.contains("option \"Kranjska Gora\" [e"), "Alone it is an error as well, and the list is open: \(reply.text)")
        reply = await alone("Town", "Kranj")
        now = try await sent("town")
        check(reply.ok && now == "Kranj", "The next text is given to the list that was open: \(now) \(reply.text)")
        func made() async -> String { await engineValue(tab, "Array.from(document.getElementById('made').children).map(b => b.textContent).join()") }
        reply = await fill([("Note", "g"), ("Labels", "blue")])
        now = await made()
        check(reply.ok && now == "blue" && reply.text.contains("\"Labels\" is empty again, and \"blue\" stands beside it now."), "A field for labels has the word once as the last one: \(now) \(reply.text)")
        reply = await alone("Labels", "light blue")
        now = await made()
        check(reply.ok && now == "blue,light blue", "And once when it is filled alone: \(now) \(reply.text)")
        reply = await alone("Free", "Londo")
        let there = await engineValue(tab, "document.activeElement.id")
        now = await holds("free")
        check(reply.ok && now == "Londo" && there == "free" && reply.text.contains("option \"Londonderry\" [e"), "One that takes any text has the focus and shows its list again: \(there) \(now) \(reply.text)")

        reply = await fill([("Note", "g"), ("To", "Atlantis")])
        now = await holds("to")
        check(!reply.ok && now.isEmpty && reply.text.hasPrefix("Filled 1 of 2 fields.") && reply.text.contains("\"To\" is empty again."), "One without suggestions for its text is left, to see what it keeps: \(now) \(reply.text)")
        reply = await fill([("Free", "Elsewhere")])
        let focus = await engineValue(tab, "document.activeElement.id")
        now = await holds("free")
        check(reply.ok && now == "Elsewhere" && focus == "free" && reply.text.hasPrefix("Filled 1 field."), "One that takes any text has the focus again afterwards: \(focus) \(reply.text)")
        reply = await fill([("Tags", "red"), ("Note", "h")])
        let chips = await engineValue(tab, "Array.from(document.getElementById('chips').children).map(c => c.textContent).join()")
        check(reply.ok && chips == "red" && reply.text.contains("\"Tags\" is empty again, and \"red\" stands beside it now."), "A field for tags does not get a word twice: \(chips) \(reply.text)")
        reply = await alone("Tags", "green")
        now = await holds("tags")
        check(reply.ok && now == "green", "A field for which the page suggests nothing is not left: \(now) \(reply.text)")
        reply = await fill([("Amount", "12,5"), ("Note", "i")])
        check(reply.ok && reply.text.contains("\"Amount\" holds something else than was given. Value now: \"12.50\""), "What the page writes in another way when the field is left is said: \(reply.text)")
        reply = await fill([("Class", "First"), ("Meals", "true"), ("Reset", "x")])
        check(!reply.ok && reply.text.hasPrefix("Filled 1 of 3 fields.") && reply.text.contains("\"Class\" is back at \"Any\".") && reply.text.contains("\"Meals\" is off again."), "A choice and a box that a later field undid are said too: \(reply.text)")

        // In a search any words do, and a suggestion may lead away.
        bench.server.put("/find", title: "Find", "<form role=search onsubmit='return false'><label>Pages <input id=note></label>" + field("words", "Words") + "</form>" + field("seek", "Seek") + "<script>\(script)wire('words', { free: true }); wire('seek', { free: true })</script>")
        await bench.open("/find")
        reply = await fill([("Pages", "all"), ("Words", "London")])
        let single = await alone("Words", "London"), seek = await alone("Seek", "London")
        hits = await engineValue(tab, "String(hits)")
        after = await holds("words")
        check(single.ok && seek.ok && seek.text.contains("option \"London\" [e"), "Nor in one that is filled alone, also when it doesn't say that it is one: \(single.text) \(seek.text)")
        check(reply.ok && hits == "0" && after == "London" && !reply.text.contains("from the suggestions") && !reply.text.contains("may want"), "In a search no suggestion is chosen: \(reply.text)")
    }

    /// A list that takes several options is given several at once.
    static func partsSeveral(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/several", title: "Several", "<label>Tags <select multiple size=4><option>Red<option>Green<option>Blue<option>Black, white</select></label><label>One <select><option>A<option>B</select></label>"
            + "<label>Days <select id=days size=3><option>Monday<option>Tuesday<option>Wednesday</select></label><label>Odd <select role=listbox><option>A<option>B</select></label>")
        await bench.open("/several")
        let tab = bench.hub.tabs[bench.chat.id]!
        func chosen() async -> String { await engineValue(tab, "Array.from(document.querySelector('select').selectedOptions).map(o => o.text).join('|')") }
        for (given, wanted) in [("Red\nBlue", "Red|Blue"), ("Green, Red", "Red|Green"), ("Black, white", "Black, white"), ("Blue", "Blue")] {
            let reply = await bench.send(.fill, BrowserArguments(fields: [.init(name: "Tags", value: given)]))
            let now = await chosen()
            check(reply.ok && now == wanted, "\(given.debugDescription) chooses \(wanted), and nothing besides: \(now) \(reply.text)")
        }
        var reply = await bench.send(.fill, BrowserArguments(ref: "Tags", text: "Red, Purple"))
        let now = await chosen()
        check(!reply.ok && reply.text.contains("Its options: \"Red\"") && now == "Blue", "One that is not there changes nothing: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: "One", text: "A\nB"))
        check(!reply.ok && reply.text.contains("takes one option"), "A list that takes one says so: \(reply.text)")
        // One with its options in the page has no menu that could open.
        func day() async -> String { await engineValue(tab, "document.getElementById('days').value") }
        reply = await bench.send(.fill, BrowserArguments(ref: "Days", text: "Monday"))
        var set = await day()
        check(reply.ok && set == "Monday", "A list that shows its options is filled by its name: \(set) \(reply.text)")
        reply = await bench.send(.click, BrowserArguments(ref: "Days"))
        set = await day()
        check(reply.ok && reply.text.contains("Clicked: listbox \"Days\"") && set != "Monday", "And clicked, which takes the option under the pointer: \(set) \(reply.text)")
        for name in ["One", "Odd"] {
            reply = await bench.send(.click, BrowserArguments(ref: name))
            check(!reply.ok && reply.text.contains("is a select, so it was not clicked"), "One whose list is a menu is not, whatever the page calls it: \(reply.text)")
        }
    }
}
