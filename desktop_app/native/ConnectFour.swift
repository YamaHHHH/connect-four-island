import AppKit
import ServiceManagement

func color(_ value: UInt32) -> NSColor {
    NSColor(calibratedRed: CGFloat((value >> 16) & 255)/255, green: CGFloat((value >> 8) & 255)/255, blue: CGFloat(value & 255)/255, alpha: 1)
}
let background = color(0xF3F5F8), ink = color(0x17283D), muted = color(0x65758A)
let teal = color(0x078477), gold = color(0xF3B34C), navy = color(0x20354F)

struct Position {
    var cells = Array(repeating: 0, count: 42)
    var moves: [Int] = []
    var turn: Int { moves.count % 2 == 0 ? 1 : -1 }
    var legal: [Int] { (0..<7).filter { cells[$0] == 0 } }
    var line: [Int] {
        for r in 0..<6 { for c in 0..<7 where cells[r*7+c] != 0 {
            for (dr,dc) in [(0,1),(1,0),(1,1),(1,-1)] {
                let points = (0..<4).map { (r+dr*$0,c+dc*$0) }
                if points.allSatisfy({ $0.0 >= 0 && $0.0 < 6 && $0.1 >= 0 && $0.1 < 7 && cells[$0.0*7+$0.1] == cells[r*7+c] }) {
                    return points.map { $0.0*7+$0.1 }
                }
            }
        }}
        return []
    }
    var lastDropIndex: Int? {
        guard let col = moves.last,
              let row = (0..<6).first(where: { cells[$0*7+col] != 0 }) else { return nil }
        return row*7+col
    }
    var winner: Int { line.first.map { cells[$0] } ?? 0 }
    var terminal: Bool { winner != 0 || legal.isEmpty }
    @discardableResult mutating func drop(_ col: Int) -> Int? {
        guard (0..<7).contains(col), cells[col] == 0, !terminal else { return nil }
        for row in stride(from: 5, through: 0, by: -1) where cells[row*7+col] == 0 {
            let index = row*7+col
            cells[index] = turn; moves.append(col); return index
        }
        return nil
    }
    func undoIndex(human: Int) -> Int? {
        moves.indices.reversed().first { ($0 % 2 == 0 ? 1 : -1) == human }
    }
    mutating func undo(human: Int) {
        guard let index = undoIndex(human: human) else { return }
        let history = Array(moves.prefix(index)); self = Position()
        for col in history { drop(col) }
    }
}

final class ResponseDecoder {
    private var buffer = Data()
    func append(_ data: Data) -> [[String:Any]] {
        buffer.append(data)
        var results: [[String:Any]] = []
        while let newline = buffer.firstIndex(of: 10) {
            let line = buffer.prefix(upTo: newline)
            buffer.removeSubrange(...newline)
            if let result = try? JSONSerialization.jsonObject(with: line) as? [String:Any] {
                results.append(result)
            }
        }
        return results
    }
}

final class InferenceClient {
    var onResult: (([String:Any]) -> Void)?
    var onFailure: ((String) -> Void)?
    private var process: Process?
    private var input: FileHandle?
    private let writer = DispatchQueue(label: "connectfour.requests")
    private let reader = DispatchQueue(label: "connectfour.responses")
    private var closing = false
    private let project: URL

    init(project: URL) { self.project = project }
    func start() throws {
        guard process?.isRunning != true else { return }
        closing = false
        let task = Process(), stdinPipe = Pipe(), stdoutPipe = Pipe(), stderrPipe = Pipe()
        let decoder = ResponseDecoder()
        let bundledWorker = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/runtime/ConnectFourAI/ConnectFourAI")
        if FileManager.default.isExecutableFile(atPath: bundledWorker.path) {
            task.executableURL = bundledWorker
            task.currentDirectoryURL = bundledWorker.deletingLastPathComponent()
        } else {
        task.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
        #if arch(arm64)
        let architecture = "-arm64"
        #else
        let architecture = "-x86_64"
        #endif
        task.arguments = [architecture, project.appendingPathComponent(".venv/bin/python").path, "-u", "-B", project.appendingPathComponent("desktop_app/inference_worker.py").path]
        task.currentDirectoryURL = project
        }
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "PYTHONHOME")
        environment.removeValue(forKey: "PYTHONPATH")
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        task.environment = environment
        task.standardInput = stdinPipe; task.standardOutput = stdoutPipe; task.standardError = stderrPipe
        input = stdinPipe.fileHandleForWriting
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self, weak task] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self?.reader.async { [weak self, weak task] in
                guard let self = self else { return }
                for result in decoder.append(data) {
                    DispatchQueue.main.async { [weak self, weak task] in
                        guard let self = self, let task = task, self.process === task, !self.closing else { return }
                        self.onResult?(result)
                    }
                }
            }
        }
        // Drain stderr to keep the subprocess from blocking on a full pipe.
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            if handle.availableData.isEmpty { handle.readabilityHandler = nil }
        }
        task.terminationHandler = { [weak self] task in
            DispatchQueue.main.async {
                guard let self = self, !self.closing, self.process === task else { return }
                self.onFailure?("The AI stopped. Choose an opponent to reconnect.")
            }
        }
        process = task
        try task.run()
    }
    func send(_ request: [String:Any]) {
        do { try start() } catch { onFailure?("Could not start the AI engine. Reinstall the app or check the development environment."); return }
        guard var data = try? JSONSerialization.data(withJSONObject: request), let handle = input, let task = process else { return }
        data.append(10)
        writer.async { [weak self] in
            do { try handle.write(contentsOf: data) }
            catch { DispatchQueue.main.async {
                guard let self = self, self.process === task, !self.closing else { return }
                self.onFailure?("The AI connection closed. Select an opponent to retry.")
            } }
        }
    }
    func stop() {
        closing = true
        try? input?.close()
        if process?.isRunning == true { process?.terminate() }
        input = nil
    }
    deinit { stop() }
}

final class ActionButton: NSButton {
    var actionBlock: (() -> Void)?
    init(_ title: String, primary: Bool = false) {
        super.init(frame: .zero)
        self.title = title; isBordered = false
        font = .systemFont(ofSize: 13, weight: .semibold)
        contentTintColor = primary ? .white : ink
        wantsLayer = true; layer?.cornerRadius = 9
        layer?.backgroundColor = (primary ? teal : NSColor.white).cgColor
        target = self; action = #selector(invoke)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func invoke() { actionBlock?() }
}

final class BoardView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var onPlay: ((Int) -> Void)?
    var position = Position() { didSet { needsDisplay = true } }
    var human = 1
    var enabled = true { didSet { buttons.forEach { $0.isEnabled = enabled && position.legal.contains($0.tag) }; needsDisplay = true } }
    private var buttons: [NSButton] = []
    private var area: NSTrackingArea?
    private var hover: Int?
    private var keyboardColumn = 3
    private var timer: Timer?
    private var falling: Int?
    private var progress: CGFloat = 0
    var layoutValues: (CGFloat, CGFloat, CGFloat) {
        let cell = max(1, min((bounds.width-28)/7, (bounds.height-54)/6))
        return ((bounds.width-cell*7)/2, 38+(bounds.height-54-cell*6)/2, cell)
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityLabel("Connect Four board")
        for c in 0..<7 {
            let button = NSButton(title: "\(c+1)", target: self, action: #selector(columnClicked(_:)))
            button.tag = c; button.isBordered = false; button.font = .systemFont(ofSize: 12, weight: .semibold)
            button.contentTintColor = color(0xBDCBD8); button.setAccessibilityLabel("Drop in column \(c+1)")
            addSubview(button); buttons.append(button)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout(); let (left,top,cell) = layoutValues
        for c in 0..<7 { buttons[c].frame = NSRect(x: left+CGFloat(c)*cell, y: top-35, width: cell, height: 27) }
        needsDisplay = true
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); if let area = area { removeTrackingArea(area) }
        area = NSTrackingArea(rect: bounds, options: [.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect], owner: self)
        addTrackingArea(area!)
    }
    @objc private func columnClicked(_ sender: NSButton) { window?.makeFirstResponder(self); onPlay?(sender.tag) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 123 || event.keyCode == 124 {
            keyboardColumn = (keyboardColumn+(event.keyCode == 123 ? 6 : 1)) % 7
            hover = keyboardColumn; needsDisplay = true
        }
        else if event.keyCode == 36 || event.keyCode == 49 { onPlay?(keyboardColumn) }
        else if let text = event.charactersIgnoringModifiers, let n = Int(text), (1...7).contains(n) { keyboardColumn = n-1; onPlay?(n-1) }
        else { super.keyDown(with: event) }
    }
    private func column(at point: NSPoint) -> Int? {
        let (left,top,cell) = layoutValues
        guard point.x >= left, point.x < left+7*cell, point.y >= top, point.y < top+6*cell else { return nil }
        return Int((point.x-left)/cell)
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if let c = column(at: convert(event.locationInWindow, from: nil)) { onPlay?(c) }
    }
    override func mouseMoved(with event: NSEvent) {
        let c = column(at: convert(event.locationInWindow, from: nil))
        if c != hover { hover = c; needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { hover = nil; needsDisplay = true }
    private func disc(_ piece: Int, x: CGFloat, y: CGFloat, radius: CGFloat) {
        color(0x14283E).setFill()
        NSBezierPath(ovalIn: NSRect(x:x-radius,y:y-radius+2,width:radius*2,height:radius*2)).fill()
        (piece == 1 ? teal : piece == -1 ? gold : color(0xEDF1F6)).setFill()
        NSBezierPath(ovalIn:NSRect(x:x-radius,y:y-radius,width:radius*2,height:radius*2)).fill()
        if piece != 0 {
            let mark = piece == 1 ? "X" : "O"
            let attributes: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize: max(12,radius*0.64),weight:.bold), .foregroundColor:piece == 1 ? NSColor.white : ink]
            let size = (mark as NSString).size(withAttributes: attributes)
            (mark as NSString).draw(at:NSPoint(x:x-size.width/2,y:y-size.height/2),withAttributes:attributes)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let (left,top,cell) = layoutValues
        color(0xDDE4EC).setFill()
        NSBezierPath(roundedRect:NSRect(x:left-12,y:top-7,width:7*cell+24,height:6*cell+24),xRadius:17,yRadius:17).fill()
        navy.setFill()
        NSBezierPath(roundedRect:NSRect(x:left-12,y:top-12,width:7*cell+24,height:6*cell+24),xRadius:17,yRadius:17).fill()
        if enabled, let h = hover, position.legal.contains(h) {
            color(0x2A455E).setFill(); NSBezierPath(roundedRect:NSRect(x:left+CGFloat(h)*cell+1,y:top,width:cell-2,height:6*cell),xRadius:8,yRadius:8).fill()
        }
        let line = position.line
        let last = position.lastDropIndex
        for i in 0..<42 {
            let x = left+(CGFloat(i%7)+0.5)*cell, y = top+(CGFloat(i/7)+0.5)*cell, r = cell*0.37
            disc(i == falling ? 0 : position.cells[i],x:x,y:y,radius:r)
            if i != falling && (line.contains(i) || (line.isEmpty && last == i)) {
                NSColor.white.setStroke(); let ring = NSBezierPath(ovalIn:NSRect(x:x-r-3,y:y-r-3,width:(r+3)*2,height:(r+3)*2))
                ring.lineWidth = line.isEmpty ? 1 : 2.5; ring.stroke()
            }
        }
        if enabled, let h = hover, position.legal.contains(h), let row = (0..<6).reversed().first(where:{position.cells[$0*7+h] == 0}) {
            let x = left+(CGFloat(h)+0.5)*cell, y = top+(CGFloat(row)+0.5)*cell, r = cell*0.27
            (human == 1 ? teal : color(0xA16F23)).setStroke()
            let ring = NSBezierPath(ovalIn:NSRect(x:x-r,y:y-r,width:r*2,height:r*2)); ring.lineWidth = 2; ring.setLineDash([3,3],count:2,phase:0); ring.stroke()
        }
        if let i = falling {
            let x = left+(CGFloat(i%7)+0.5)*cell, target = top+(CGFloat(i/7)+0.5)*cell
            let start = top-cell*0.4, ease = 1-pow(1-progress,3)
            disc(position.cells[i], x:x, y:start+(target-start)*ease, radius:cell*0.37)
        }
    }
    func animate(index: Int, completion: @escaping () -> Void) {
        cancelAnimation(); falling = index; progress = 0
        let start = ProcessInfo.processInfo.systemUptime, duration = 0.15+Double(index/7)*0.024
        let timer = Timer(timeInterval:1.0/60,repeats:true) { [weak self] _ in
            guard let self = self else { return }
            self.progress = min(1,CGFloat((ProcessInfo.processInfo.systemUptime-start)/duration)); self.needsDisplay = true
            if self.progress >= 1 { self.cancelAnimation(); completion() }
        }
        self.timer = timer; RunLoop.main.add(timer,forMode:.common)
    }
    func cancelAnimation() { timer?.invalidate(); timer = nil; falling = nil; needsDisplay = true }
}

func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, tint: NSColor = ink) -> NSTextField {
    let result = NSTextField(labelWithString:text)
    result.font = .systemFont(ofSize:size,weight:weight); result.textColor = tint
    result.lineBreakMode = .byWordWrapping; return result
}

// Keep the top-center anchor separate from the fitted frame. A larger board can
// shift inward at a screen edge without moving the miniature board's saved spot.
struct IslandLocation: Codable {
    let display: UInt32
    let x: CGFloat
    let y: CGFloat

    func frame(size: NSSize, in area: NSRect) -> NSRect {
        let width = min(size.width, area.width), height = min(size.height, area.height)
        let left = area.minX + x * area.width - width/2
        let bottom = area.minY + y * area.height - height
        return NSRect(x:min(max(round(left), area.minX), area.maxX-width),
                      y:min(max(round(bottom), area.minY), area.maxY-height),
                      width:width, height:height)
    }
    init(display: UInt32, topCenter: NSPoint, in area: NSRect) {
        self.display = display
        x = min(1,max(0,(topCenter.x-area.minX)/area.width))
        y = min(1,max(0,(topCenter.y-area.minY)/area.height))
    }
}

extension NSScreen {
    var islandDisplayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    var islandArea: NSRect { visibleFrame.insetBy(dx:6, dy:6) }
}

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var fold: (() -> Void)?
    var onDrag: ((_ topCenter: NSPoint, _ pointer: NSPoint, _ finished: Bool) -> Void)?
    private var dragStart: (pointer: NSPoint, topCenter: NSPoint)?
    private var didDrag = false

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            guard !event.modifierFlags.contains(.control), let content = contentView else { break }
            let point = content.convert(event.locationInWindow, from:nil)
            let header = (content as? GameView)?.dragHeader ?? .zero
            guard content is IslandCapsule || header.contains(point) else { break }
            dragStart = (convertPoint(toScreen:event.locationInWindow), NSPoint(x:frame.midX,y:frame.maxY))
            didDrag = false
            return
        case .leftMouseDragged, .leftMouseUp:
            guard let start = dragStart else { break }
            let pointer = convertPoint(toScreen:event.locationInWindow)
            let dx = pointer.x-start.pointer.x, dy = pointer.y-start.pointer.y
            let finished = event.type == .leftMouseUp
            didDrag = didDrag || hypot(dx,dy) >= 4
            if didDrag {
                onDrag?(NSPoint(x:start.topCenter.x+dx,y:start.topCenter.y+dy),pointer,finished)
            } else if finished, let capsule = contentView as? IslandCapsule,
                      capsule.bounds.contains(capsule.convert(event.locationInWindow,from:nil)) {
                capsule.performClick(nil)
            }
            if finished { dragStart = nil }
            return
        default: break
        }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) { fold?() }
}

func islandControl(_ symbol: String, _ name: String) -> NSButton {
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)!
    let button = NSButton(image: image, target: nil, action: nil)
    button.isBordered = false
    button.contentTintColor = .white
    button.toolTip = name
    button.setAccessibilityLabel(name)
    return button
}

final class IslandCapsule: NSButton {
    static let previewSize = NSSize(width: 144, height: 140)
    override var isFlipped: Bool { true }
    private var position = Position()
    private var heading = "Connect Four"

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.previewSize))
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.backgroundColor = color(0x141A21).cgColor
        setAccessibilityLabel("Expand Connect Four Island")
        update(position: Position(), busy: false, status: "Your turn")
    }
    func update(position: Position, busy: Bool, status: String) {
        self.position = position
        heading = busy ? "AI is thinking…" : "Connect Four"
        let summary = "\(position.moves.count) of 42 pieces. \(status)"
        setAccessibilityValue(summary)
        toolTip = "\(summary) Click to expand or drag to move."
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white
        ]
        (heading as NSString).draw(at: NSPoint(x: 14, y: 7), withAttributes: attributes)
        let chevron = NSBezierPath()
        chevron.move(to: NSPoint(x: bounds.maxX-24, y: 13))
        chevron.line(to: NSPoint(x: bounds.maxX-20, y: 17))
        chevron.line(to: NSPoint(x: bounds.maxX-16, y: 13))
        chevron.lineWidth = 1.5
        NSColor.lightGray.setStroke()
        chevron.stroke()

        let cell = min((bounds.width-28)/7, (bounds.height-40)/6)
        guard cell > 0 else { return }
        let left = (bounds.width - cell*7)/2
        let top: CGFloat = 28
        let board = NSRect(x:left-5, y:top-4, width:cell*7+10, height:cell*6+8)
        navy.setFill()
        NSBezierPath(roundedRect:board, xRadius:9, yRadius:9).fill()
        let winningLine = position.line
        let last = position.lastDropIndex
        let empty = color(0x566A7B)
        let green = color(0x22B9A5)
        for (index, piece) in position.cells.enumerated() {
            let x = left + CGFloat(index % 7)*cell
            let y = top + CGFloat(index / 7)*cell
            let rect = NSRect(x:x, y:y, width:cell, height:cell).insetBy(dx:cell*0.16, dy:cell*0.16)
            let disc = NSBezierPath(ovalIn:rect)
            (piece == 1 ? green : piece == -1 ? gold : empty).setFill()
            disc.fill()
            if winningLine.contains(index) || (winningLine.isEmpty && index == last) {
                NSColor.white.setStroke()
                disc.lineWidth = 1.5
                disc.stroke()
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class GameView: NSView {
    override var isFlipped: Bool { true }
    let heading = label("Connect Four", size: 19, weight: .bold, tint: .white)
    var dragHeader: NSRect { NSRect(x:0,y:0,width:max(0,bounds.width-86),height:38) }
    let options = islandControl("slider.horizontal.3", "Game settings")
    let fold = islandControl("chevron.up", "Collapse island")
    let opponentTitle = label("Opponent", size: 11, tint: .secondaryLabelColor)
    let depthTitle = label("Depth · 1–42", size: 11, tint: .secondaryLabelColor)
    let model = NSSegmentedControl(labels:["CNN","Linear","Logistic"],trackingMode:.selectOne,target:nil,action:nil)
    let depth = NSTextField(string:"2")
    let applyDepth = NSButton(title:"Apply",target:nil,action:nil)
    let moveNow = ActionButton("Play best move now")
    let side = NSPopUpButton(frame:.zero,pullsDown:false)
    let board = BoardView(frame:.zero)
    let status = label("Your turn",size:14,weight:.semibold,tint:.white)
    let detail = label("Choose a column.",size:11,tint:color(0xB8C6D1))
    let count = label("0 / 42",size:11,tint:color(0xB8C6D1))
    let newButton = ActionButton("New game",primary:true), undoButton = ActionButton("Undo turn")
    var showsSettings = false {
        didSet { updateSettingsVisibility() }
    }
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        layer?.backgroundColor = color(0x141A21).cgColor
        layer?.cornerRadius = 22
        heading.toolTip = "Drag to move the island"
        model.selectedSegment = 0
        model.setAccessibilityLabel("AI opponent")
        depth.setAccessibilityLabel("Search depth from 1 to 42")
        (depth.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        side.addItems(withTitles:["You go first","AI goes first"])
        side.setAccessibilityLabel("Starting player")
        count.alignment = .right
        for control in [undoButton, moveNow] {
            control.layer?.backgroundColor = color(0x34404F).cgColor
            control.contentTintColor = .white
        }
        for control in [heading, options, fold, opponentTitle, depthTitle, model, depth,
                        applyDepth, side, board, status, detail, count, newButton, undoButton, moveNow] as [NSView] {
            addSubview(control)
        }
        updateSettingsVisibility()
    }
    required init?(coder:NSCoder) { fatalError() }
    private func updateSettingsVisibility() {
        for control in [opponentTitle, depthTitle, model, depth, applyDepth, side] as [NSView] {
            control.isHidden = !showsSettings
        }
        options.contentTintColor = showsSettings ? color(0x6BDDCB) : .white
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, m: CGFloat = 16
        heading.frame = NSRect(x:m+2,y:12,width:w-120,height:26)
        options.frame = NSRect(x:w-83,y:8,width:32,height:32)
        fold.frame = NSRect(x:w-47,y:8,width:32,height:32)
        opponentTitle.frame = NSRect(x:m,y:46,width:160,height:16)
        depthTitle.frame = NSRect(x:w-124,y:46,width:108,height:16)
        model.frame = NSRect(x:m,y:64,width:w-152,height:27)
        depth.frame = NSRect(x:w-124,y:66,width:43,height:23)
        applyDepth.frame = NSRect(x:w-80,y:62,width:65,height:29)
        side.frame = NSRect(x:m,y:94,width:148,height:27)
        let boardTop: CGFloat = showsSettings ? 122 : 38
        board.frame = NSRect(x:m,y:boardTop,width:w-2*m,height:max(56,h-boardTop-102))
        status.frame = NSRect(x:m+2,y:h-95,width:w-100,height:20)
        count.frame = NSRect(x:w-79,y:h-94,width:60,height:17)
        detail.frame = NSRect(x:m+2,y:h-74,width:w-2*m-4,height:30)
        newButton.frame = NSRect(x:m,y:h-41,width:88,height:28)
        undoButton.frame = NSRect(x:m+96,y:h-41,width:86,height:28)
        moveNow.frame = NSRect(x:w-157,y:h-41,width:141,height:28)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    var window: IslandPanel!
    let capsule = IslandCapsule()
    let islandMenu = NSMenu()
    private let locationKey = "islandLocation.v1"
    private var location: IslandLocation?
    var expanded = false
    var hasStartedGame = false
    var view: GameView!
    var inference: InferenceClient!
    var position = Position()
    var human = 1, revision = 0, searchDepth = 2
    var busy = false, animating = false, reduceMotion = false
    var error = "", note = "Choose a column. You play X."
    var pending: [String:Any]?
    func applicationDidFinishLaunching(_ notification:Notification) {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let project = bundle.pathExtension == "app" ? bundle.deletingLastPathComponent() : URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        inference = InferenceClient(project:project)
        inference.onResult = { [weak self] in self?.receive($0) }
        inference.onFailure = { [weak self] message in guard let self = self else { return }; self.busy = false; self.error = message; self.note = message; self.refresh() }
        window = IslandPanel(contentRect: NSRect(origin:.zero, size:IslandCapsule.previewSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing:.buffered, defer:false)
        window.title = "Connect Four Island"
        // Keep the board clickable above desktop icons and below ordinary app windows.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenNone, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.appearance = NSAppearance(named: .darkAqua)
        if let data = UserDefaults.standard.data(forKey:locationKey) {
            location = try? JSONDecoder().decode(IslandLocation.self,from:data)
        }
        window.onDrag = { [weak self] anchor, pointer, finished in
            self?.moveIsland(to:anchor, pointer:pointer, finished:finished)
        }
        window.fold = { [weak self] in self?.setExpanded(false) }
        view = GameView(frame:.zero)
        capsule.target = self; capsule.action = #selector(toggleIsland)
        view.fold.target = self; view.fold.action = #selector(toggleIsland)
        view.options.target = self; view.options.action = #selector(toggleSettings)
        view.model.target = self; view.model.action = #selector(settingsChanged)
        view.depth.target = self; view.depth.action = #selector(applySearchDepth)
        view.applyDepth.target = self; view.applyDepth.action = #selector(applySearchDepth)
        view.moveNow.actionBlock = { [weak self] in
            guard let self = self, self.busy else { return }
            self.inference.send(["revision":self.revision, "action":"moveNow"])
        }
        view.side.target = self; view.side.action = #selector(newGame)
        view.newButton.actionBlock = { [weak self] in self?.newGame() }
        view.undoButton.actionBlock = { [weak self] in self?.undoTurn() }
        view.board.onPlay = { [weak self] in self?.play($0) }
        buildIslandMenu()
        NotificationCenter.default.addObserver(self, selector:#selector(positionIsland),
            name:NSApplication.didChangeScreenParametersNotification, object:nil)
        setExpanded(false)
    }
    func buildIslandMenu() {
        islandMenu.addItem(withTitle:"Expand / Collapse",action:#selector(toggleIsland),keyEquivalent:"").target = self
        islandMenu.addItem(withTitle:"Open at Login",action:#selector(toggleLogin(_:)),keyEquivalent:"").target = self
        islandMenu.addItem(withTitle:"Reduce Motion",action:#selector(toggleMotion(_:)),keyEquivalent:"").target = self
        islandMenu.addItem(.separator())
        islandMenu.addItem(withTitle:"Quit Connect Four",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q").target = NSApp
        islandMenu.delegate = self
        capsule.menu = islandMenu
        view.menu = islandMenu
    }
    func menuWillOpen(_ menu: NSMenu) {
        menu.item(withTitle:"Open at Login")?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
    @objc func toggleLogin(_ sender: NSMenuItem) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() }
            else if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            else {
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            let alert = NSAlert(error:error)
            alert.runModal()
        }
    }
    @objc func toggleMotion(_ sender:NSMenuItem) { reduceMotion.toggle(); sender.state = reduceMotion ? .on : .off }
    @objc func toggleIsland() { setExpanded(!expanded) }
    @objc func toggleSettings() {
        view.showsSettings.toggle()
        positionIsland()
        window.makeFirstResponder(view.board)
    }
    private var islandSize: NSSize {
        expanded ? NSSize(width:374,height:view.showsSettings ? 576 : 492) : IslandCapsule.previewSize
    }
    private func moveIsland(to anchor: NSPoint, pointer: NSPoint, finished: Bool) {
        guard let screen = NSScreen.screens.first(where:{ $0.frame.contains(pointer) }) ?? window.screen ?? NSScreen.main else { return }
        let area = screen.islandArea
        let requested = IslandLocation(display:screen.islandDisplayID,topCenter:anchor,in:area)
        let frame = requested.frame(size:islandSize,in:area)
        window.setFrame(frame,display:true)
        let actual = IslandLocation(display:screen.islandDisplayID,topCenter:NSPoint(x:frame.midX,y:frame.maxY),in:area)
        location = actual
        if finished, let data = try? JSONEncoder().encode(actual) {
            UserDefaults.standard.set(data,forKey:locationKey)
        }
    }
    @objc func positionIsland() {
        guard let screen = NSScreen.screens.first(where:{ $0.islandDisplayID == location?.display }) ?? NSScreen.main else { return }
        let area = screen.islandArea
        let anchor = location ?? IslandLocation(display:screen.islandDisplayID,
                            topCenter:NSPoint(x:area.midX,y:area.maxY),in:area)
        window.setFrame(anchor.frame(size:islandSize,in:area),display:true)
        window.invalidateShadow()
    }
    func setExpanded(_ value: Bool) {
        expanded = value
        window.contentView = value ? view : capsule
        positionIsland()
        if value {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view.board)
            if !hasStartedGame { hasStartedGame = true; request() }
        } else {
            window.resignKey()
            if !window.isVisible { window.orderFront(nil) }
        }
    }
    var ready: Bool { !busy && !animating && error.isEmpty && !position.terminal && position.turn == human }
    func play(_ col:Int) {
        guard ready, let index = position.drop(col) else { return }
        note = "You chose column \(col+1)."; request(); animate(index)
    }
    func cancelMotion() { view.board.cancelAnimation(); animating = false; pending = nil }
    @objc func newGame() {
        cancelMotion(); human = view.side.indexOfSelectedItem == 0 ? 1 : -1; position = Position()
        note = "A fresh board. Find your next four."; request(); window.makeFirstResponder(view.board)
    }
    @objc func undoTurn() {
        guard position.undoIndex(human:human) != nil else { return }
        cancelMotion(); position.undo(human:human); note = "Your turn again. Try a different idea."; request(); window.makeFirstResponder(view.board)
    }
    @objc func applySearchDepth() {
        guard let value = Int(view.depth.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)),
              (1...42).contains(value) else {
            view.depth.selectText(nil)
            note = "Enter a whole number from 1 to 42. Current depth: \(searchDepth)."
            refresh(); return
        }
        view.depth.stringValue = String(value)
        if value != searchDepth {
            searchDepth = value
            settingsChanged()
        } else { window.makeFirstResponder(view.board) }
    }
    @objc func settingsChanged() {
        cancelMotion(); note = "\(["CNN","Linear regression","Logistic regression"][view.model.selectedSegment]) · \(searchDepth) moves ahead."
        request(); window.makeFirstResponder(view.board)
    }
    func request() {
        revision += 1; error = ""; busy = !position.terminal && position.turn != human
        inference.send(["revision":revision,"model":["cnn","linear","logistic"][view.model.selectedSegment],"depth":searchDepth,"progress":true,"moves":position.moves,"play":busy])
        refresh()
    }
    func receive(_ response:[String:Any]) {
        guard response["revision"] as? Int == revision else { return }
        if let level = response["progress"] as? Int, let target = response["target"] as? Int {
            note = "Depth \(level) of \(target) complete · 30-second search limit."
            refresh(); return
        }
        if animating { pending = response; return }
        busy = false
        if let message = response["error"] as? String { error = message; note = message; refresh(); return }
        if let col = response["col"] as? Int {
            guard !position.terminal, position.turn != human else { refresh(); return }
            guard let index = position.drop(col) else { error = "Invalid AI move. Start a new game."; note = error; refresh(); return }
            let reason = response["reason"] as? String ?? "model"
            note = "Column \(col+1) · AI \(reason.hasPrefix("block+") ? "blocks a threat" : reason == "win" ? "connects four" : "makes its move")."
            if let level = response["completed"] as? Int, let target = response["target"] as? Int {
                note += " Depth \(level) of \(target)."
            }
            refresh(); animate(index)
        } else { refresh() }
    }
    func animate(_ index:Int) {
        guard !reduceMotion else { refresh(); return }
        animating = true; refresh(); let generation = revision
        view.board.animate(index:index) { [weak self] in
            guard let self = self, self.revision == generation else { return }
            self.animating = false
            let result = self.pending; self.pending = nil
            if let result = result { self.receive(result) } else { self.refresh() }
        }
    }
    func refresh() {
        guard view != nil else { return }
        if position.winner != 0 { view.status.stringValue = position.winner == human ? "You connected four!" : "AI wins. Rematch?" }
        else if position.legal.isEmpty { view.status.stringValue = "A well-played draw." }
        else if !error.isEmpty { view.status.stringValue = "Choose another opponent" }
        else if animating { view.status.stringValue = "Piece is landing…" }
        else { view.status.stringValue = busy ? "AI is thinking…" : "Your turn" }
        view.moveNow.isHidden = !busy
        view.detail.stringValue = note
        view.count.stringValue = "\(position.moves.count) / 42"
        capsule.update(position: position, busy: busy, status: view.status.stringValue)
        view.undoButton.isEnabled = position.undoIndex(human:human) != nil
        view.board.position = position; view.board.human = human; view.board.enabled = ready
        view.board.setAccessibilityValue("\(position.moves.count) pieces. \(view.status.stringValue)")
    }
    func windowWillClose(_ notification:Notification) { inference.stop(); NSApp.terminate(nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // AppKit can close its last ordinary window while the desktop panel is still visible.
        return false
    }
    func applicationWillTerminate(_ notification:Notification) { view?.board.cancelAnimation(); inference?.stop() }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool { setExpanded(true); return true }
}

func exportIcon(to directory: URL) throws {
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    for base in [16,32,128,256,512] { for scale in [1,2] {
        let size = base*scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
        navy.setFill(); NSBezierPath(roundedRect:NSRect(x:64,y:64,width:896,height:896),xRadius:200,yRadius:200).fill()
        for (x,y,c) in [(320,704,teal),(704,704,color(0xECF2F7)),(320,320,gold),(704,320,teal)] {
            color(0x14283E).setFill(); NSBezierPath(ovalIn:NSRect(x:x-142,y:y-155,width:284,height:284)).fill()
            c.setFill(); NSBezierPath(ovalIn:NSRect(x:x-142,y:y-142,width:284,height:284)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(name))
    }}
}

if let index = CommandLine.arguments.firstIndex(of:"--export-icon"), CommandLine.arguments.count > index+1 {
    try exportIcon(to:URL(fileURLWithPath:CommandLine.arguments[index+1]))
} else if let index = CommandLine.arguments.firstIndex(of:"--verify-positions"), CommandLine.arguments.count > index+1 {
    let data = try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[index+1]))
    let fixtures = try JSONSerialization.jsonObject(with:data) as! [[String:Any]]
    for fixture in fixtures {
        var position = Position()
        for col in fixture["moves"] as! [Int] { precondition(position.drop(col) != nil) }
        precondition(position.cells == fixture["cells"] as! [Int])
        precondition(position.winner == fixture["winner"] as! Int)
        precondition(position.legal == fixture["legal"] as! [Int])
    }
    print("Native board matches the original Python board on \(fixtures.count) positions.")
} else if CommandLine.arguments.contains("--self-test") {
    let area = NSRect(x:-1600,y:24,width:1600,height:960)
    let saved = IslandLocation(display:2,topCenter:NSPoint(x:-80,y:174),in:area)
    let mini = saved.frame(size:IslandCapsule.previewSize,in:area)
    let open = saved.frame(size:NSSize(width:374,height:576),in:area)
    precondition(area.contains(mini) && area.contains(open))
    precondition(mini.midX == -80 && mini.maxY == 174)
    precondition(open.maxX == area.maxX && open.minY == area.minY)
    var p = Position()
    for c in [0,1,0,1,0,1,0] { precondition(p.drop(c) != nil) }
    precondition(p.winner == 1 && p.drop(2) == nil)
    p.undo(human:1); precondition(!p.terminal && p.moves.count == 6)
    var q = Position(); q.drop(3); q.drop(2); q.drop(4); q.undo(human:-1)
    precondition(q.moves == [3] && q.turn == -1)
    var r = Position(); for _ in 0..<6 { r.drop(0) }; precondition(r.drop(0) == nil)
    precondition(r.drop(-1) == nil && r.drop(7) == nil)
    let decoder = ResponseDecoder()
    precondition(decoder.append(Data("{\"revision\":".utf8)).isEmpty)
    let decoded = decoder.append(Data("3}\n{\"revision\":4}\n".utf8))
    precondition(decoded.count == 2 && decoded[0]["revision"] as? Int == 3 && decoded[1]["revision"] as? Int == 4)
    precondition(decoder.append(Data("invalid\n".utf8)).isEmpty)
    print("Native tests passed: wins, undo, full/invalid columns, terminal guard, and chunked AI responses.")
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate(); app.delegate = delegate; app.run()
}
