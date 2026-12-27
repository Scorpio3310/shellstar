import Foundation

// Aster's drawing in letters, row by row: a letter for each cell, a cell for each point. Which colour a letter has: `AsterInk`. How
// they are put together: AsterArt.swift. "." is clear, and "x17" after a row says that it stands there so often. Own drawings only.

/// A piece of the drawing.
struct AsterPiece: Sendable, ExpressibleByStringLiteral {
    let wide: Int, high: Int
    let cells: [UInt8]

    init(stringLiteral text: String) {
        var rows: [[UInt8]] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " x")
            rows += Array(repeating: Array(parts[0].utf8), count: parts.count > 1 ? Int(parts[1]) ?? 1 : 1)
        }
        let wide = rows.map(\.count).max() ?? 0
        (self.wide, high) = (wide, rows.count)
        cells = rows.flatMap { $0 + Array(repeating: UInt8(ascii: "."), count: wide - $0.count) }
    }
}

enum AsterPieces {
    // MARK: The star
    /// Without its hands and lower arms.
    static let trunk: AsterPiece = """
        ........hhM........
        .......hHhMM.......
        ......hHhMMMm......
        ......hhMMMMm......
        ......hMMMMMm......
        ......hhMMMMm......
        .....hMMMMMMMm.....
        ...hMMMMMMMMMMMm...
        ..hMMMMMMMMMMMMMm..
        .hMMMMMMMMMMMMMMMm.
        hMMMMMMMMMMMMMMMMMm x6
        MMMMMMMMMMMMMMMMMMM
        .MMMMMMMMMMMMMMMMM.
        ..MMMMMMMMMMMMMMM..
        ...mMMMMMMMMMMMm...
        .....mMMMMMMMm.....
        ......hMMMMMm...... x4
        ......mMMMMmm......
        ......mmmmmmm......
        """
    static let rightRest: AsterPiece = """
        ......hhM..
        ....hhhMMm.
        ..hhhMMMMMm
        MMMMMMMMMMm
        MMMMMMMMMMm
        MMMMMMMMMm.
        MMMMMMMmm..
        MMMMMmm....
        """
    static let rightUp: AsterPiece = """
        .....hhM..
        ....hHhMM.
        ...hhMMMMm
        ...hMMMMMm
        .hhMMMMMMm
        hMMMMMMMm.
        MMMMMMMm..
        MMMMMMm...
        MMMMMm....
        """
    /// Between those a hand has two places more: a little under the uppermost, and a little over the foremost.
    static let rightUpper: AsterPiece = """
        ......hhM..
        .....hHhMM.
        ...hhMMMMMm
        ..hhMMMMMMm
        hMMMMMMMMMm
        MMMMMMMMMm.
        MMMMMMMMm..
        MMMMMMMm...
        MMMMMMm....
        """
    static let rightLower: AsterPiece = """
        .......hhM..
        ...hhhhMMMm.
        MMMMMMMMMMMm x3
        MMMMMMMMMMm.
        MMMMMMMMmm..
        MMMMMmmm....
        MMmmm.......
        """
    static let rightReach: AsterPiece = """
        ......hhhhM..
        MMMMMMhMMMMm.
        MMMMMMMMMMMMm x3
        MMMMMMMMMMMm.
        mmmmmmmmmmm..
        """
    static let leftRest: AsterPiece = """
        ..hHh......
        .hHhhhM....
        hHhMMMMMM..
        hhMMMMMMMMM
        hMMMMMMMMMM
        .mMMMMMMMMM
        ..mmMMMMMMM
        ....mmMMMMM
        """
    static let leftUp: AsterPiece = """
        ..hHh.....
        .hHhMM....
        hHhMMMM...
        hhMMMMm...
        hMMMMMMMm.
        .mMMMMMMMM
        ..mMMMMMMM
        ...mMMMMMM
        ....mMMMMM
        """
    static let leftUpper: AsterPiece = """
        ..hHh......
        .hHhhM.....
        hHhMMMMM...
        hhMMMMMMM..
        hMMMMMMMMMM
        .mMMMMMMMMM
        ..mMMMMMMMM
        ...mMMMMMMM
        ....mMMMMMM
        """
    static let leftLower: AsterPiece = """
        ..hHh.......
        .hHhhMMMM...
        hHhMMMMMMMMM
        hhMMMMMMMMMM
        hMMMMMMMMMMM
        .mMMMMMMMMMM
        ..mmMMMMMMMM
        ....mmmMMMMM
        .......mmmMM
        """
    static let leftReach: AsterPiece = """
        ..hhhhh......
        .hHhMMMMMMMMM
        hHhMMMMMMMMMM
        hhMMMMMMMMMMM
        hMMMMMMMMMMMM
        .mMMMMMMMMMMM
        ..mmmmmmmmmmm
        """
    static let lowerRight: AsterPiece = """
        MMMMMMM....
        MMMMMMMhM..
        MMMMMMMMMm.
        MMMMMMMMMMm
        MMMMMMMMMMm
        ..mmMMMMMmm
        ....mMMMmm.
        ......mmm..
        """
    static let lowerLeft: AsterPiece = """
        ....hMMMMMM
        ..hhMMMMMMM
        .hhMMMMMMMM
        hhMMMMMMMMM
        hMMMMMMMMMM
        mMMMMMMmm..
        .mMMMmm....
        ..mmm......
        """
    /// The trunk's last two rows once more, on the feet: when the body rises from them, there is no gap.
    static let ankles: AsterPiece = """
        ..mMMMMmm..
        ..mmmmmmm..
        """
    static let feet: AsterPiece = """
        ..fff.fff..
        mffff.mffff
        fffff.fffff
        """
    static let tapping: AsterPiece = """
        ..fff.fffff
        mffff.mffff
        fffff......
        """
    // Its face.
    static let eye: AsterPiece = """
        .KK.
        KwwK
        KwKK
        KKKK
        .KK.
        """
    static let eyesHalf: AsterPiece = """
        KKKK
        KKKK
        .KK.
        """
    static let eyesShut: AsterPiece = "KKKK"
    static let eyesSleeps: AsterPiece = """
        K..K
        .KK.
        """
    static let eyesHappy: AsterPiece = """
        .KK.
        KKKK
        K..K
        """
    static let winceLeft: AsterPiece = """
        K...
        .KK.
        ...K
        .KK.
        K...
        """
    static let winceRight: AsterPiece = """
        ...K
        .KK.
        K...
        .KK.
        ...K
        """
    static let mouthSmall: AsterPiece = """
        K...K
        .KKK.
        """
    static let mouthFlat: AsterPiece = "KKKKK"
    static let mouthRound: AsterPiece = """
        KKK
        KKK
        """
    static let mouthTalks: AsterPiece = """
        KKKKK
        KPPPK
        .KKK.
        """
    static let mouthLaugh: AsterPiece = """
        KKKKKKK
        .KKKKK.
        .KPPPK.
        ..KKK..
        """

    // MARK: Its things
    static let screen: AsterPiece = """
        .iiiiiiiiiiiiiiiiiiiiiiiiii.
        ikkkkkkkkkkkkkkkkkkkkkkkkkkj x17
        ibbbbbbbbbbbbbbbbbbbbbbbbbbj
        .jjjjjjjjjjjjjjjjjjjjjjjjjj.
        ...........jnnnnj...........
        ........bbbbbbbbbbbb........
        """
    static let prompt: AsterPiece = """
        EE..
        .EE.
        ..EE
        .EE.
        EE..
        """
    static let page: AsterPiece = """
        iiiiiiiiiiiiiiiii.....
        iWWWWWWWWWWWWWWWbb....
        iWWWWWWWWWWWWWWWbqb...
        iWWWWWWWWWWWWWWWbqqb..
        iWWWWWWWWWWWWWWWbqqqb.
        iWWWWWWWWWWWWWWWbbbbbb
        iWWWWWWWWWWWWWWWWWWWWb x23
        jjjjjjjjjjjjjjjjjjjjjj
        """
    static let lens: AsterPiece = """
        .........CCCCC....
        .......CCCCCCCCC..
        ......CCCcccccCCC.
        ......CCwwcccccCC.
        .....CCwccccccccCC
        yyyyyCCcccccccccCC
        YYYYYCCcccccccccCC
        yyyyyCCcccccccccCC
        .....CCcccccccccCC
        ......CCcccccccCC.
        ......CCCcccccCCC.
        .......CCCCCCCCC..
        .........CCCCC....
        """
    static let sheet: AsterPiece = """
        .iiiiiiiiiiiiiiiiiiiiiiiiii.
        iqqqqWWWWWWWWWWWWWWWWWWWWWWb x25
        .jjjjjjjjjjjjjjjjjjjjjjjjjj.
        """
    static let browser: AsterPiece = """
        .iiiiiiiiiiiiiiiiiiiiiiiiii.
        ibbbbbbbbbbbbbbbbbbbbbbbbbbj
        ibRRbYYbEEbbWWWWWWWWWWWWWbbj
        ibRRbYYbEEbbWWWWWWWWWWWWWbbj
        ibbbbbbbbbbbbbbbbbbbbbbbbbbj
        iWWWWWWWWWWWWWWWWWWWWWWWWWWj x19
        .jjjjjjjjjjjjjjjjjjjjjjjjjj.
        """
    static let landscape: AsterPiece = """
        cccccccccccccccccccccc
        ccccccccccccccccYYYccc
        cccwwwcccccccccYYYYYcc
        ccwwwwwccccccccYYYYYcc
        cccccccccccccccYYYYYcc
        ccccccEEccccccccYYYccc
        ccccEEEEEEcccccccccccc
        ccEEEEEEEEEEccccGGGGcc
        EEEEEEEEEEEEEGGGGGGGGG
        EEEEEEEEEEEEEEEGGGGGGG
        """
    static let speech: AsterPiece = """
        ..VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV..
        .VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV.
        VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV x10
        .VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV.
        ..UUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUU..
        """
    static let tail: AsterPiece = """
        ...VVVVVV
        ..VVVVV..
        .VVVV....
        VV.......
        """
    static let cloud: AsterPiece = """
        .......aaaaaaaaa.....aaaaaaa......
        .....aaDDDDDDDDDaaaaaDDDDDDDaa....
        ...aaDDDDDDDDDDDDDDDDDDDDDDDDDaa..
        ..aDDDDDDDDDDDDDDDDDDDDDDDDDDDDDa.
        .aDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDa
        aDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDa x5
        .aDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDa
        ..aDDDDDDDDDDDDDDDDDDDDDDDDDDDDaa.
        ...aaDDDDDDDDDDDDDDDDDDDDDDDDDaa..
        .....aaaDDDDDDDaaaaaDDDDDDaaa.....
        ........aaaaaaa.....aaaaaa........
        """
    static let puff: AsterPiece = """
        .aa.
        aDDa
        .aa.
        """
    static let lit: AsterPiece = """
        .L.
        LLL
        .L.
        """
    static let bright: AsterPiece = """
        ..L..
        .LLL.
        LLLLL
        .LLL.
        ..L..
        """
    static let slab: AsterPiece = """
        .iiiiiiiiiiiiiiiiiiiiiiiiiiii.
        ibbbjbbbbbjbbbbbjbbbbbjbbbbbbj
        ibbbjbbbbbjbbbbbjbbbbbjbbbbbbj
        bbbbjbbbbbjbbbbbjbbbbbjbbbbbbj
        .jjjjjjjjjjjjjjjjjjjjjjjjjjjj.
        """
    static let mark: AsterPiece = """
        .SSOOo.
        SSOOOOo
        SOOOOOo x8
        .SOOOo. x4
        ..OOo..
        ..OOo..
        .......
        .......
        .SOOOo.
        .OOOOo.
        .OOOOo.
        ..ooo..
        """
    static let tick: AsterPiece = """
        ..................EEE.
        .................eEEEE
        ................eEEEEG
        ...............eEEEEG.
        ..............eEEEEG..
        .............eEEEEG...
        ............eEEEEG....
        ...........eEEEEG.....
        .ee.......eEEEEG......
        eEEE.....eEEEEG.......
        eEEEE...eEEEEG........
        .EEEEE.eEEEEG.........
        ..EEEEEEEEEG..........
        ...EEEEEEEG...........
        ....EEEEEG............
        .....EEEG.............
        ......GG..............
        """
    static let cross: AsterPiece = """
        RR.....RR
        RRR...RRR
        .RRR.RRR.
        ..RRRRR..
        ...RRR...
        ..RRRRR..
        .RRR.RRR.
        RRR...RRR
        RR.....RR
        """
    static let sign: AsterPiece = """
        ......XXXRRRR......
        ....XXRRRRRRRRR....
        ...XRRRRRRRRRRRR...
        ..XRRRRRRRRRRRRRR..
        .XRRRRRRRRRRRRRRRr.
        .XRRRRRRRRRRRRRRRr.
        XRRRRRRRRRRRRRRRRRr x7
        .RRRRRRRRRRRRRRRRr.
        .RRRRRRRRRRRRRRRRr.
        ..RRRRRRRRRRRRRRr..
        ...RRRRRRRRRRRRr...
        ....rRRRRRRRRrr....
        ......rrrrrrr......
        ........bbj........ x7
        """
    static let clock: AsterPiece = """
        .......iiiiiii.......
        .....iiiiiiiiiii.....
        ....iiiiWWWWWbbbb....
        ...iiiWWWWWWWWWbbb...
        ..iiWWWWWWWWWWWWWbb..
        .iiiWWWWWWWWWWWWWbbb.
        .iiWWWWWWWWWWWWWWWbb.
        iiiWWWWWWWWWWWWWWWbbb
        iiWWWWWWWWWWWWWWWWWbb x5
        bbbWWWWWWWWWWWWWWWjjj
        .bbWWWWWWWWWWWWWWWjj.
        .bbbWWWWWWWWWWWWWjjj.
        ..bbWWWWWWWWWWWWWjj..
        ...bbbWWWWWWWWWjjj...
        ....bbbbWWWWWjjjj....
        .....jjjjjjjjjjj.....
        .......jjjjjjj.......
        """
    static let bell: AsterPiece = """
        ..YYY..
        .YYYYy.
        YYYYYyy
        yyyyyyy
        """
    static let zBig: AsterPiece = """
        ggggggggg
        ggggggggg
        .....ggg.
        ....ggg..
        ...ggg...
        ..ggg....
        .ggg.....
        ggggggggg
        ggggggggg
        """
    static let zSmall: AsterPiece = """
        gggggg
        ...gg.
        ..gg..
        .gg...
        gggggg
        """
    static let spark: AsterPiece = """
        ..Y..
        ..Y..
        YYwYY
        ..Y..
        ..Y..
        """
    static let glint: AsterPiece = """
        .Y.
        YwY
        .Y.
        """

    // MARK: The small ones, and the number
    static let littleRest: AsterPiece = """
        .......hhM.......
        ......hHMMm......
        ......hMMMm......
        .hhh..hMMMm..hhM.
        hHMMM.hMMMm.hMMMm
        hMMMMMMMMMMMMMMMm
        .mMMMMMMMMMMMMMm.
        ..mMMMMMMMMMMMm..
        ...hMMMMMMMMMm...
        ..hMMMMMMMMMMMm..
        .hMMMMMMMMMMMMMm.
        hMMMMMMMMMMMMMMMm
        mMMMm.hMMMm.mMMmm
        .mmm..hMMMm..mmm.
        ......hMMMm......
        ......mmmmm......
        .....fff.fff.....
        ....ffff.ffff....
        """
    static let littleWaves: AsterPiece = """
        .......hhM...hhM.
        ......hHMMm.hMMMm
        ......hMMMm.hMMMm
        .hhh..hMMMmhMMMm.
        hHMMM.hMMMMMMMm..
        hMMMMMMMMMMMMMm..
        .mMMMMMMMMMMMm...
        ..mMMMMMMMMMMm...
        ...hMMMMMMMMMm...
        ..hMMMMMMMMMMMm..
        .hMMMMMMMMMMMMMm.
        hMMMMMMMMMMMMMMMm
        mMMMm.hMMMm.mMMmm
        .mmm..hMMMm..mmm.
        ......hMMMm......
        ......mmmmm......
        .....fff.fff.....
        ....ffff.ffff....
        """
    static let littleHangs: AsterPiece = """
        .......hhM.......
        ......hHMMm......
        ......hMMMm...... x3
        .hhh.hMMMMMm.hhM.
        hHMMMMMMMMMMMMMMm
        hMMMMMMMMMMMMMMMm
        .mmmMMMMMMMMMmmm.
        ...hMMMMMMMMMm...
        .hhMMMMMMMMMMMhM.
        hMMMMMMMMMMMMMMMm
        mMMMm.hMMMm.mMMmm
        .mmm..hMMMm..mmm.
        ......hMMMm......
        ......mmmmm......
        .....fff.fff.....
        ....ffff.ffff....
        """
    static let littleEye: AsterPiece = """
        wK
        KK
        KK
        """
    static let littleMark: AsterPiece = """
        SOo x4
        .Oo
        ...
        SOo
        OOo
        """
    static let littleCross: AsterPiece = """
        RR...RR
        .RR.RR.
        ..RRR..
        .RR.RR.
        RR...RR
        """
    static let digits: [Character: AsterPiece] = [
        "+": """
            ......
            ......
            ..gg..
            ..gg..
            gggggg
            gggggg
            ..gg..
            ..gg..
            ......
            """,
        "0": """
            .gggg.
            gg..gg x7
            .gggg.
            """,
        "1": """
            ..gg..
            .ggg..
            gggg..
            ..gg.. x5
            gggggg
            """,
        "2": """
            .gggg.
            gg..gg
            ....gg
            ....gg
            ...gg.
            ..gg..
            .gg...
            gg....
            gggggg
            """,
        "3": """
            .gggg.
            gg..gg
            ....gg
            ....gg
            ..ggg.
            ....gg
            ....gg
            gg..gg
            .gggg.
            """,
        "4": """
            ....gg
            ...ggg
            ..gggg
            .gg.gg
            gg..gg
            gggggg
            gggggg
            ....gg
            ....gg
            """,
        "5": """
            gggggg
            gg....
            gg....
            ggggg.
            ....gg x3
            gg..gg
            .gggg.
            """,
        "6": """
            .gggg.
            gg..gg
            gg....
            gg....
            ggggg.
            gg..gg x3
            .gggg.
            """,
        "7": """
            gggggg
            gggggg
            ....gg
            ....gg
            ...gg.
            ...gg.
            ..gg.. x3
            """,
        "8": """
            .gggg.
            gg..gg x3
            .gggg.
            gg..gg x3
            .gggg.
            """,
        "9": """
            .gggg.
            gg..gg x3
            .ggggg
            ....gg
            ....gg
            gg..gg
            .gggg.
            """,
    ]
}
