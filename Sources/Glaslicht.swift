import AppKit
import Accelerate
import Carbon
import IOKit.hid

final class Hinge {
    let manager = IOHIDManagerCreate(nil, 0)
    var device: IOHIDDevice?
    var nextSearch = Date.distantPast
    init() {
        let match = ["VendorID": 0x05ac, "PrimaryUsagePage": 0x20, "PrimaryUsage": 0x8a]
        let usage = ["VendorID": 0x05ac, "DeviceUsagePage": 0x20, "DeviceUsage": 0x8a]
        IOHIDManagerSetDeviceMatchingMultiple(manager, [match, usage] as CFArray)
        IOHIDManagerOpen(manager, 0)
    }
    func read() -> Double? {
        if device == nil && Date() >= nextSearch {
            nextSearch = Date().addingTimeInterval(3)
            device = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first
        }
        guard let d = device else { return nil }
        var bytes = [UInt8](repeating: 0, count: 8)
        var length = bytes.count
        guard IOHIDDeviceGetReport(d, kIOHIDReportTypeFeature, 1, &bytes, &length) == kIOReturnSuccess,
              length >= 3, bytes[0] == 1 else { device = nil; return nil }
        let value = Int(bytes[1]) + Int(bytes[2]) * 256
        return value <= 180 ? Double(value) : nil
    }
}

struct Key {
    var text: String
    var width: CGFloat = 1
    var upper: String = ""
}
struct Keyboard {
    let name: String
    let rows: [[Key]]
    let codes: [[Int]]
    let iso: Bool
    init() {
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        let type = LMGetKbdType()
        iso = KBGetLayoutType(Int16(type)) == kKeyboardISO
        let isISO = iso
        let title = TISGetInputSourceProperty(source, kTISPropertyLocalizedName)
        name = title.map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? "Standard"
        func chars(_ codes: [Int]) -> [Key] {
            codes.map { code in
                guard let raw else { return Key(text: "") }
                let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
                let layout = UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UCKeyboardLayout.self)
                var dead: UInt32 = 0, length = 0
                var out = [UniChar](repeating: 0, count: 8)
                func legend(_ modifiers: UInt32) -> String {
                dead = 0
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), modifiers,
                    UInt32(type), UInt32(kUCKeyTranslateNoDeadKeysMask), &dead, 8, &length, &out)
                return status == noErr ? String(utf16CodeUnits: out, count: length) : ""
                }
                let base = legend(0), shifted = legend(2)
                let letter = base.count == 1 && base.first?.isLetter == true && base.uppercased().count == 1
                return Key(text:letter ? base.uppercased() : base,
                           upper:letter || shifted == base ? "" : shifted)
            }
        }
        func k(_ s: String, _ w: CGFloat = 1) -> Key { Key(text:s, width:w) }
        let fn = [k("esc",2)] + (1...12).map { k("F" + String($0)) } + [k("Touch ID",1)]
        let num = chars([50,18,19,20,21,23,22,26,28,25,29,27,24]) + [k("⌫",2)]
        let q = [k("⇥",1.5)] + chars([12,13,14,15,17,16,32,34,31,35,33,30]) +
            (isISO ? [k("↵",1.5)] : chars([42]).map { k($0.text,1.5) })
        let a = [k("⇪",1.75)] + chars([0,1,2,3,5,4,38,40,37,41,39]) +
            (isISO ? chars([42]) + [k("",1.25)] : [k("↵",2.25)])
        let z = [k("⇧",isISO ? 1.25 : 2.25)] + (isISO ? chars([10]) : []) +
            chars([6,7,8,9,11,45,46,43,47,44]) + [k("⇧",2.75)]
        rows = [fn,num,q,a,z,[k("fn"),k("⌃"),k("⌥"),k("⌘",1.25),k("",5.5),k("⌘",1.25),k("⌥"),k("◀"),k("▲▼"),k("▶")]]
        codes = [
            [53,122,120,99,118,96,97,98,100,101,109,103,111,-1],
            [50,18,19,20,21,23,22,26,28,25,29,27,24,51],
            [48,12,13,14,15,17,16,32,34,31,35,33,30,isISO ? 36 : 42],
            [57,0,1,2,3,5,4,38,40,37,41,39] + (isISO ? [42,-1] : [36]),
            [56] + (isISO ? [10] : []) + [6,7,8,9,11,45,46,43,47,44,60],
            [63,59,58,55,49,54,61,123,126,124]
        ]
        withExtendedLifetime(source) {}
    }
}

final class Glass: NSView {
    var keyboard = Keyboard() { didSet { texture = nil } }
    var pressed = Set<Int>() {
        didSet {
            if oldValue != pressed { texture = nil; needsDisplay = true }
        }
    }
    private var texture: NSImage?
    private var diffuse: NSImage?
    // Work in premultiplied RGBA so spreading light keeps transparent edges color-correct.
    private func softened(_ source:NSImage) -> NSImage? {
        guard let cg = source.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return nil }
        let width = cg.width, height = cg.height
        func surface() -> CGContext? {
            CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let input=surface(),let output=surface(),let a=input.data,let b=output.data else { return nil }
        input.draw(cg,in:CGRect(x:0,y:0,width:width,height:height))
        var src=vImage_Buffer(data:a,height:UInt(height),width:UInt(width),rowBytes:input.bytesPerRow)
        var dst=vImage_Buffer(data:b,height:UInt(height),width:UInt(width),rowBytes:output.bytesPerRow)
        let radius = max(3,Int((Double(width)/source.size.width*5).rounded()) | 1)
        let flags = vImage_Flags(kvImageEdgeExtend)
        for _ in 0..<3 {
            guard vImageBoxConvolve_ARGB8888(&src,&dst,nil,0,0,UInt32(radius),UInt32(radius),nil,flags)==kvImageNoError else { return nil }
            swap(&src,&dst)
        }
        guard let result=output.makeImage() else { return nil }
        return NSImage(cgImage:result,size:source.size)
    }
    private let pitch = 19.0
    private let functionIcons = ["sun.min","sun.max","rectangle.3.group","magnifyingglass","mic","moon",
                                 "backward.fill","playpause.fill","forward.fill","speaker.slash.fill","speaker.wave.1.fill","speaker.wave.3.fill"]
    var angle = 105.0, strength = 1.0, eyeHeight = 350.0
    var panelWidth = 345.0
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let scale = bounds.width / panelWidth
        let theta = angle * .pi / 180
        // A stationary eye in desk coordinates, transformed into the rotating display frame.
        let eyeForward = 440.0
        let eyeAlong = eyeForward*cos(theta) + eyeHeight*sin(theta)
        let eyeNormal = max(1,eyeForward*sin(theta) - eyeHeight*cos(theta))
        let opticalRise = cos(theta) + eyeAlong*sin(theta)/eyeNormal
        // Keep six distinguishable rows on the glass when the ideal image crosses the hinge.
        let rise = min(1.05,0.27 + log1p(exp(8*(opticalRise-0.27)))/8)
        let boardWidth = 15*pitch
        let boardHeight = 6*pitch
        if texture == nil {
            let size = NSSize(width:boardWidth*4,height:boardHeight*4)
            let image = NSImage(size:size)
            image.lockFocus()
            if let local = NSGraphicsContext.current?.cgContext {
                local.scaleBy(x:4,y:4)
                drawKeys(local)
            }
            image.unlockFocus()
            diffuse = softened(image)
            texture = image
        }
        guard let texture else { return }
        ctx.clear(dirtyRect)
        NSGraphicsContext.current?.imageInterpolation = .high
        let backing = window?.backingScaleFactor ?? 1
        // Round adjacent band boundaries to the same device pixel to avoid translucent seams.
        func height(_ d:Double) -> Double {
            ((rise*d*eyeNormal/(eyeNormal+d*sin(theta))-3)*scale*backing).rounded()/backing
        }
        for band in 0..<Int(boardHeight) {
            let d = 22+Double(band)
            let lo = height(d), hi = height(d+1)
            guard hi>lo else { continue }
            let w = boardWidth*scale*eyeNormal/(eyeNormal+(d+0.5)*sin(theta))
            let depth = (Double(band)+0.5)/boardHeight
            let focus = diffuse == nil ? 1 : 0.92-0.13*depth
            let rayCos = eyeNormal/hypot(eyeNormal,eyeAlong-(lo+hi)/(2*scale))
            let reflectance = 0.045 + 0.955*pow(1-rayCos,5)
            let fade = min(1.15,reflectance/0.048)*exp(-0.12*depth)
            let dest = NSRect(x:bounds.midX-w/2,y:lo,width:w,height:hi-lo)
            let sample = NSRect(x:0,y:Double(band)*4,width:boardWidth*4,height:4)
            diffuse?.draw(in:dest,from:sample,operation:.sourceOver,fraction:strength*fade*(1-focus))
            texture.draw(in:dest,from:sample,operation:.sourceOver,fraction:min(1,strength*fade*focus))
        }
    }
    private func drawKeys(_ ctx: CGContext) {
        for (r,row) in keyboard.rows.enumerated() {
            var left = -row.reduce(0) { $0 + $1.width } * pitch / 2
            for (index,key) in row.enumerated() {
                let w = key.width*pitch
                defer { left += w }
                let isoReturn = keyboard.iso && r == 2 && key.text == "↵"
                if keyboard.iso && r == 3 && key.text.isEmpty && key.width == 1.25 { continue }
                ctx.saveGState()
                ctx.translateBy(x:left+7.5*pitch,y:Double(r)*pitch)
                let arrow = r == 5 && index >= row.count-3
                let split = key.text == "▲▼"
                let caps = split ? ["▴","▾"] : [key.text == "◀" ? "◂" : key.text == "▶" ? "▸" : key.text]
                for (part,legend) in caps.enumerated() {
                    ctx.saveGState()
                    let h = arrow ? pitch/2 : pitch
                    if arrow && (!split || part == 1) { ctx.translateBy(x:0,y:h) }
                    let rect = CGRect(x:1.05,y:0.95,width:w-2.1,height:h-1.9)
                    let path = NSBezierPath(roundedRect:rect,xRadius:2.5,yRadius:2.5)
                    if isoReturn {
                        path.removeAllPoints()
                        let outline = [CGPoint(x:1,y:1),CGPoint(x:w-1,y:1),CGPoint(x:w-1,y:2*pitch-1),
                                       CGPoint(x:pitch*0.25+1,y:2*pitch-1),CGPoint(x:pitch*0.25+1,y:pitch-1),
                                       CGPoint(x:1,y:pitch-1)]
                        path.move(to:outline[0])
                        for pt in outline.dropFirst() { path.line(to:pt) }
                        path.close(); path.lineJoinStyle = .round
                    }
                    let code = split && part == 1 ? 125 : keyboard.codes[r][index]
                    let active = pressed.contains(code)
                    if active {
                        ctx.translateBy(x:0,y:-1.1)
                        NSColor(calibratedRed:0.70,green:0.89,blue:1.0,alpha:0.70).setFill()
                        path.fill()
                        NSColor(white:1,alpha:0.96).setStroke()
                        path.lineWidth=0.82
                        path.stroke()
                    }
                    let light = active ? 1 : 0.99*exp(-Double(r)*0.021)
                    NSColor(white:0.045,alpha:light*0.16).setFill(); path.fill()
                    ctx.setShadow(offset:.zero,blur:2.4,color:NSColor(white:0.9,alpha:0.22).cgColor)
                    ctx.saveGState()
                    let rim = NSGradient(starting:NSColor(white:1,alpha:light*0.43),
                                         ending:NSColor(white:1,alpha:light*0.095))
                    path.lineWidth = 0.38
                    ctx.beginPath()
                    var points = [NSPoint](repeating:.zero,count:3)
                    for i in 0..<path.elementCount {
                        switch path.element(at:i,associatedPoints:&points) {
                        case .moveTo: ctx.move(to:points[0])
                        case .lineTo: ctx.addLine(to:points[0])
                        case .curveTo: ctx.addCurve(to:points[2],control1:points[0],control2:points[1])
                        case .closePath: ctx.closePath()
                        default: break
                        }
                    }
                    ctx.setLineWidth(0.38)
                    ctx.replacePathWithStrokedPath()
                    ctx.clip()
                    rim?.draw(in:path.bounds.insetBy(dx:-1,dy:-1),angle:90)
                    ctx.restoreGState()
                    ctx.translateBy(x:0,y:h); ctx.scaleBy(x:1,y:-1)
                    ctx.setShadow(offset:.zero,blur:2.6,color:NSColor(white:1,alpha:0.46).cgColor)
                    let ink = NSColor(white:1,alpha:light)
                    func printLegend(_ value:String, _ size:Double, _ x:Double, _ y:Double) {
                        let text = value as NSString
                        let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:size,weight:.medium),.foregroundColor:ink]
                        let extent = text.size(withAttributes:attrs)
                        text.draw(at:CGPoint(x:x-extent.width/2,y:y-extent.height/2),withAttributes:attrs)
                    }
                    func symbol(_ name:String,_ size:Double,_ x:Double,_ y:Double) {
                        let config = NSImage.SymbolConfiguration(pointSize:size,weight:.regular)
                            .applying(NSImage.SymbolConfiguration(paletteColors:[ink]))
                        if let icon = NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(config) {
                            icon.draw(at:NSPoint(x:x-icon.size.width/2,y:y-icon.size.height/2),
                                      from:.zero,operation:.sourceOver,fraction:1)
                        }
                    }
                    if r == 0 && (1...12).contains(index) {
                        symbol(functionIcons[index-1],5.4,w/2,h*0.60)
                        printLegend(legend,2.9,w/2,h*0.26)
                    } else if legend == "Touch ID" {
                        NSColor(white:0.75,alpha:0.12).setStroke()
                        let ring = NSBezierPath(ovalIn:CGRect(x:w/2-5.8,y:h/2-5.8,width:11.6,height:11.6))
                        ring.lineWidth=0.48; ring.stroke()
                    } else if legend == "fn" {
                        printLegend("fn",3.3,w*0.70,h*0.72)
                        symbol("globe",5.2,w*0.35,h*0.32)
                    } else if ["⌃","⌥","⌘"].contains(legend) {
                        let label = ["⌃":"control","⌥":"option","⌘":"command"][legend]!
                        printLegend(legend,5.1,index <= 3 ? w*0.68 : w*0.32,h*0.68)
                        printLegend(label,3.0,w/2,h*0.27)
                    } else if ["⇥","⇪","⇧","↵","⌫"].contains(legend) {
                        let signs = ["⇥":"arrow.right.to.line","⇪":"capslock","⇧":"shift",
                                     "↵":"return","⌫":"delete.left"]
                        let name = signs[legend]!
                        let x = index == 0 ? 6.0 : w-6.0
                        if NSImage(systemSymbolName:name,accessibilityDescription:nil) != nil {
                            symbol(name,5.6,x,h/2)
                        } else { printLegend(legend,5.8,x,h/2) }
                    } else if !key.upper.isEmpty {
                        printLegend(key.upper,4.2,w/2,h*0.69)
                        printLegend(legend,4.8,w/2,h*0.32)
                    } else {
                        printLegend(legend,arrow ? 4.5 : legend == "esc" ? 4.1 : 6.0,
                                    legend == "esc" ? w*0.28 : w/2,h/2)
                    }
                    ctx.restoreGState()
                }
                ctx.restoreGState()
            }
        }
    }
}

final class ReflectionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class Controller: NSObject, NSApplicationDelegate {
    let glass = Glass(), menu = NSMenu()
    private let sensorQueue = DispatchQueue(label: "Glaslicht.Scharnier", qos: .utility)
    private lazy var hinge = Hinge() // Only accessed on sensorQueue.
    private var reading = false
    private var measured: Double?
    private var lastRead = Date.distantPast
    private var motion: Timer?
    private var targetAngle = 105.0
    private var lastFrame = 0.0
    private func aim(at angle:Double) {
        targetAngle = angle
        guard motion == nil, abs(glass.angle-angle)>0.015 else { return }
        lastFrame = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval:1/60.0,repeats:true) { [weak self] _ in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let amount = -expm1(-(now-self.lastFrame)/0.105)
            self.lastFrame = now
            self.glass.angle += (self.targetAngle-self.glass.angle)*amount
            if abs(self.targetAngle-self.glass.angle)<0.015 {
                self.glass.angle = self.targetAngle
                self.motion?.invalidate()
                self.motion = nil
            }
            self.glass.needsDisplay = true
        }
        motion = clock
        RunLoop.main.add(clock,forMode:.common)
    }
    private var keysTimer: Timer?
    private var inputAllowed = false
    private var checkedAccess = Date.distantPast
    private var showPresses = true
    private var flashUntil: [Int:Double] = [:]
    private var tap: CFMachPort?
    private var retryTapAfter = 0.0
    private func startTapIfNeeded(_ now:Double) {
        guard tap == nil, now >= retryTapAfter else { return }
        retryTapAfter = now+3
        let mask:CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.tailAppendEventTap,options:.listenOnly,
            eventsOfInterest:mask,callback:{ _,type,event,data in
                guard let data else { return nil }
                let owner=Unmanaged<Controller>.fromOpaque(data).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let port=owner.tap { CGEvent.tapEnable(tap:port,enable:true) }
                } else if type == .keyDown || type == .flagsChanged {
                    let code=Int(event.getIntegerValueField(.keyboardEventKeycode))
                    if type == .keyDown || CGEventSource.keyState(.combinedSessionState,key:CGKeyCode(code)) {
                        owner.flashUntil[code]=ProcessInfo.processInfo.systemUptime+0.18
                        owner.glass.pressed.insert(code)
                    }
                }
                return nil
            },userInfo:Unmanaged.passUnretained(self).toOpaque()) else { return }
        let source = CFMachPortCreateRunLoopSource(nil,port,0)
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        tap = port
        CGEvent.tapEnable(tap:port,enable:true)
    }
    private let pressesMenu = NSMenuItem()
    @objc func togglePresses() {
        if !inputAllowed {
            _ = CGRequestListenEventAccess()
            checkedAccess = .distantPast
            showPresses = true
        } else { showPresses.toggle() }
        prefs.set(showPresses,forKey:"showPresses")
        refreshKeys()
    }
    private func refreshKeys() {
        if Date().timeIntervalSince(checkedAccess)>2 {
            inputAllowed = CGPreflightListenEventAccess()
            checkedAccess = Date()
        }
        let title = inputAllowed ? "Gedrückte Tasten anzeigen" : "Tastenanzeige freigeben …"
        if pressesMenu.title != title { pressesMenu.title = title }
        pressesMenu.state = showPresses && inputAllowed ? .on : .off
        guard enabled, showPresses, inputAllowed, window?.isVisible == true else {
            if let port=tap { CFMachPortInvalidate(port); tap=nil }
            flashUntil.removeAll(keepingCapacity:true)
            if !glass.pressed.isEmpty { glass.pressed = [] }
            return
        }
        let now=ProcessInfo.processInfo.systemUptime
        startTapIfNeeded(now)
        flashUntil=flashUntil.filter { $0.value>now }
        var down = Set(flashUntil.keys)
        for row in glass.keyboard.codes {
            for code in row where code >= 0 && CGEventSource.keyState(.combinedSessionState,key:CGKeyCode(code)) {
                down.insert(code)
            }
        }
        if CGEventSource.keyState(.combinedSessionState,key:125) { down.insert(125) }
        if down != glass.pressed { glass.pressed = down }
    }
    private let appearanceStatus = NSMenuItem()
    private var changingAppearance = false
    @objc func enableDarkMode() {
        guard !changingAppearance else { return }
        changingAppearance = true
        DispatchQueue.global(qos: .userInitiated).async {
            let code = """
            tell application "System Events"
                tell appearance preferences to set dark mode to true
            end tell
            """
            var error: NSDictionary?
            NSAppleScript(source: code)?.executeAndReturnError(&error)
            let success = error == nil
            DispatchQueue.main.async {
                self.changingAppearance = false
                self.appearanceStatus.title = success ? "Dunkelmodus aktiviert" : "Dunkelmodus: Freigabe prüfen"
            }
        }
    }
    private func sample() {
        guard !reading, Date().timeIntervalSince(lastRead) >= 0.045 else { return }
        reading = true
        lastRead = Date()
        sensorQueue.async {
            let value = self.hinge.read()
            DispatchQueue.main.async { self.measured = value; self.reading = false }
        }
    }
    let prefs = UserDefaults.standard
    var item: NSStatusItem!, window: NSWindow!, timer: Timer?
    let status = NSMenuItem(), layout = NSMenuItem()
    var manual = false, enabled = true
    var lastScan = Date.distantPast
    func applicationDidFinishLaunching(_ note: Notification) {
        prefs.register(defaults:["intensity":1.0,"angle":105.0,"height":350.0])
        if !prefs.bool(forKey:"brightDefault18") {
            prefs.set(1.0,forKey:"intensity")
            prefs.set(true,forKey:"brightDefault18")
        }
        showPresses = prefs.object(forKey:"showPresses") as? Bool ?? true
        let main = NSMenu()
        let root = NSMenuItem()
        main.addItem(root)
        let commands = NSMenu(title:"Glaslicht")
        let exit = commands.addItem(withTitle:"Glaslicht beenden",action:#selector(quit),keyEquivalent:"q")
        exit.target = self
        root.submenu = commands
        NSApp.mainMenu = main
        manual = prefs.bool(forKey:"manual")
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName:"keyboard", accessibilityDescription:"Glaslicht")
        menu.addItem(status); menu.addItem(layout); menu.addItem(.separator())
        appearanceStatus.title = "Systemdarstellung"
        menu.addItem(appearanceStatus)
        add("Dunkelmodus einschalten",#selector(enableDarkMode),false)
        pressesMenu.target = self
        pressesMenu.action = #selector(togglePresses)
        menu.addItem(pressesMenu)
        add("Reflexion aktiv",#selector(toggle),enabled)
        add("Winkel manuell wählen",#selector(mode),manual)
        slider("Manueller Winkel (°)","angle",60,145)
        slider("Reflexionsstärke","intensity",0.03,1.0)
        slider("Augenhöhe über Scharnier (mm)","height",200,580)
        menu.addItem(.separator()); add("Glaslicht beenden",#selector(quit),false)
        item.menu = menu
        let overlay = ReflectionPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],
                                      backing:.buffered,defer:false)
        overlay.isFloatingPanel = true
        overlay.hidesOnDeactivate = false
        overlay.animationBehavior = .none
        window = overlay
        window.backgroundColor = .clear; window.isOpaque = false; window.hasShadow = false
        window.ignoresMouseEvents = true; window.level = .statusBar
        window.collectionBehavior = [.canJoinAllApplications,.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
        window.contentView = glass
        window.isMovable = false
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(self,selector:#selector(restoreOverlayOrder(_:)),name:event,object:nil)
        }
        if showPresses && !CGPreflightListenEventAccess() && !prefs.bool(forKey:"offeredPressAccess20") {
            prefs.set(true,forKey:"offeredPressAccess20")
            _ = CGRequestListenEventAccess()
        }
        refreshKeys()
        let keysClock = Timer(timeInterval:1/60.0,repeats:true) { [weak self] _ in self?.refreshKeys() }
        RunLoop.main.add(keysClock,forMode:.common)
        keysTimer = keysClock
        tick()
        if NSApp.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) != .darkAqua { enableDarkMode() } else { appearanceStatus.title = "Dunkelmodus aktiv" }
        let clock = Timer(timeInterval:0.05,repeats:true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(clock,forMode:.common); timer=clock
    }
    @objc private func restoreOverlayOrder(_ notification:Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.enabled else { return }
            self.tick()
            if self.window.isVisible { self.window.orderFrontRegardless() }
        }
    }
    func add(_ title:String,_ action:Selector,_ checked:Bool) {
        let m = NSMenuItem(title:title,action:action,keyEquivalent:""); m.target=self
        m.state = checked ? .on : .off; menu.addItem(m)
    }
    func slider(_ label:String,_ id:String,_ lo:Double,_ hi:Double) {
        let box = NSView(frame:NSRect(x:0,y:0,width:248,height:46))
        let title = NSTextField(labelWithString:label); title.frame=NSRect(x:15,y:25,width:223,height:17)
        let s = NSSlider(value:prefs.double(forKey:id),minValue:lo,maxValue:hi,target:self,action:#selector(adjust))
        s.identifier=NSUserInterfaceItemIdentifier(id); s.frame=NSRect(x:13,y:4,width:221,height:20)
        box.addSubview(title); box.addSubview(s); let m=NSMenuItem(); m.view=box; menu.addItem(m)
    }
    @objc func adjust(_ s:NSSlider) { prefs.set(s.doubleValue,forKey:s.identifier!.rawValue); tick() }
    @objc func toggle(_ m:NSMenuItem) { enabled.toggle(); m.state=enabled ? .on:.off; tick() }
    @objc func mode(_ m:NSMenuItem) { manual.toggle(); prefs.set(manual,forKey:"manual"); m.state=manual ? .on:.off; tick() }
    @objc func quit() { NSApp.terminate(nil) }
    func tick() {
        guard let screen = NSScreen.screens.first(where:{ CGDisplayIsBuiltin(($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0) != 0 }) else {
            status.title="Kein internes Display"; window.orderOut(nil); return
        }
        if Date().timeIntervalSince(lastScan)>2 {
            let kb=Keyboard()
            if kb.name != glass.keyboard.name || kb.iso != glass.keyboard.iso {
                glass.keyboard=kb; glass.needsDisplay=true
            }
            layout.title="Tastatur · " + kb.name + (kb.iso ? " (ISO)" : "")
            lastScan=Date()
        }
        let visible=enabled
        if !manual && visible { sample() }
        let live = manual || !visible ? nil : measured
        let a=live ?? prefs.double(forKey:"angle")
        status.title = !enabled ? "Reflexion pausiert" :
            String(format:"%.0f° · %@",a,live != nil ? "Scharnier" : manual ? "Manuell" : "Ersatzwinkel")
        guard visible else { if window.isVisible { window.orderOut(nil) }; return }
        let id=(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
        let mm=CGDisplayScreenSize(id).width
        let width=(250...420).contains(mm) ? mm : 345
        var placement = screen.frame
        let dock = max(0,screen.visibleFrame.minY-screen.frame.minY)
        placement.origin.y += dock
        placement.size.height -= dock
        if window.frame != placement { window.setFrame(placement,display:true) }
        let intensity=prefs.double(forKey:"intensity"), height=prefs.double(forKey:"height")
        aim(at:a)
        if glass.strength != intensity || glass.eyeHeight != height || glass.panelWidth != width {
            glass.strength=intensity; glass.eyeHeight=height; glass.panelWidth=width; glass.needsDisplay=true
        }
        if !window.isVisible { window.orderFrontRegardless() }
    }
}
if CommandLine.arguments.contains("--sensor") {
    print(Hinge().read().map { String($0) + "°" } ?? "Kein Sensorzugriff")
} else {
    let app=NSApplication.shared
    let controller=Controller()
    app.setActivationPolicy(.regular); app.delegate=controller
    withExtendedLifetime(controller) { app.run() }
}
