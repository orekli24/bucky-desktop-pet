import AppKit
import CoreGraphics
import ServiceManagement

// Bucky is a local, offline macOS menu-bar companion.
private enum Mood { case loaf, walk, sleep, stretch, sit, follow, edge, meow, held, jump, yawn, chase, swat, unravel, bite }
private enum Destination { case wander, nap, perch }
private enum YawnEnd { case calm, nap, stretch }

private struct Ledge {
    let windowID: CGWindowID
    let offset: CGFloat
}

private final class Sprite {
    let image: NSImage
    let bitmap: NSBitmapImageRep
    init?(name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let data = try? Data(contentsOf: url),
              let bitmap = NSBitmapImageRep(data: data),
              let image = NSImage(data: data) else { return nil }
        self.image = image
        self.bitmap = bitmap
    }
    var pixelsWide: CGFloat { CGFloat(bitmap.pixelsWide) }
    var pixelsHigh: CGFloat { CGFloat(bitmap.pixelsHigh) }
    func opaque(x: CGFloat, y: CGFloat) -> Bool {
        let px = Int(x * pixelsWide)
        // Bitmap rows have their origin at the top.
        let py = Int((1 - y) * pixelsHigh)
        guard px >= 0, py >= 0, px < bitmap.pixelsWide, py < bitmap.pixelsHigh else { return false }
        return (bitmap.colorAt(x: px, y: py)?.alphaComponent ?? 0) > 0.4
    }
}

private final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// The toy uses a separate, always-click-through transparent window; the
// loose strand can extend outside Bucky's own sprite without blocking work.
private final class YarnView: NSView {
    var ball: NSImage?
    var center = NSPoint.zero
    var endpoint: NSPoint?
    var radius: CGFloat = 15
    var angle: CGFloat = 0
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)
        if let end = endpoint {
            let path = NSBezierPath()
            let start = NSPoint(x:center.x,y:center.y-radius*0.38)
            let dx = end.x-start.x
            path.move(to:start)
            path.curve(to:end,
                       controlPoint1:NSPoint(x:start.x+dx*0.25,y:start.y-8),
                       controlPoint2:NSPoint(x:start.x+dx*0.70,y:end.y-5))
            path.lineCapStyle = .round
            path.lineWidth = 3
            NSColor(calibratedRed:0.48,green:0.25,blue:0.30,alpha:0.97).setStroke()
            path.stroke()
            path.lineWidth = 1.4
            NSColor(calibratedRed:0.84,green:0.51,blue:0.59,alpha:1).setStroke()
            path.stroke()
        }
        if let ball = ball {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .none
            ctx.translateBy(x:center.x,y:center.y)
            ctx.rotate(by:angle)
            ball.draw(in:NSRect(x:-radius,y:-radius,width:radius*2,height:radius*2),
                      from:.zero,operation:.sourceOver,fraction:1)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

private final class PetView: NSView {
    weak var pet: PetController?
    var sprite: Sprite?
    var flippedCat = false
    var width: CGFloat = 170
    var breathing: CGFloat = 0
    var sleepy = false
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var artworkRect: NSRect {
        guard let sprite = sprite else { return .zero }
        let scale = width / 350
        let w = (sprite.pixelsWide * scale).rounded()
        let h = (sprite.pixelsHigh * scale + breathing).rounded()
        return NSRect(x: ((bounds.width-w)/2).rounded(), y: 4, width: w, height: h)
    }
    func hitsCat(_ point: NSPoint) -> Bool {
        let r = artworkRect
        guard r.contains(point), let sprite = sprite else { return false }
        var x = (point.x-r.minX)/r.width
        let y = (point.y-r.minY)/r.height
        if flippedCat { x = 1-x }
        return sprite.opaque(x: x, y: y)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)
        guard let sprite = sprite else { return }
        let r = artworkRect
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .none
        if flippedCat {
            ctx.translateBy(x: bounds.width, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        sprite.image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        if sleepy {
            let a: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: max(10, width/15), weight: .semibold),
                .foregroundColor: NSColor(calibratedWhite: 0.58, alpha: 0.86),
                .strokeColor: NSColor(calibratedWhite: 0.13, alpha: 0.62),
                .strokeWidth: -1.5
            ]
            let offset = CGFloat(sin(ProcessInfo.processInfo.systemUptime*1.7))*2
            ("z z" as NSString).draw(at: NSPoint(x: max(3, r.minX+8), y: min(bounds.height-20, r.maxY+4+offset)), withAttributes: a)
        }
    }
    override func mouseDown(with event: NSEvent) { pet?.beginHold() }
    override func mouseDragged(with event: NSEvent) { pet?.drag() }
    override func mouseUp(with event: NSEvent) { pet?.endHold() }
    override func rightMouseDown(with event: NSEvent) {
        if let menu = pet?.menu { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}

private final class PetController: NSObject, NSApplicationDelegate {
    let defaults = UserDefaults.standard
    let menu = NSMenu()
    let view = PetView(frame: .zero)
    var panel: PetPanel!
    var toyPanel: PetPanel!
    let toyView = YarnView(frame: .zero)
    var status: NSStatusItem!
    var timer: Timer?
    var sprites: [String: Sprite] = [:]
    var sound: NSSound?

    var mood: Mood = .loaf
    var pose = "loaf"
    var until: TimeInterval = 0
    var target: NSPoint?
    var destination: Destination = .wander
    var ledge: Ledge?
    var pendingLedge: Ledge?
    var lastLedgePoll: TimeInterval = 0
    var position = NSPoint.zero
    var lastMouse = NSEvent.mouseLocation
    var lastMouseMove: TimeInterval = 0
    var followCooldown: TimeInterval = 0
    var facingRight = false
    var hidden = false
    var held = false
    var dragged = false
    var holdStart = NSPoint.zero
    var holdOffset = NSPoint.zero
    var lastTick: TimeInterval = 0
    var animationClock: TimeInterval = 0
    var spriteWidth: CGFloat = 170
    var soundEnabled = true
    var following = true
    var lazy = true
    var edgeEnabled = true
    var autoYarn = true
    var autoYarnItem: NSMenuItem!
    var activityStart: TimeInterval = 0
    var yawnEnd: YawnEnd = .calm
    var jumpFrom = NSPoint.zero
    var jumpTo = NSPoint.zero
    var jumpFrame = NSRect.zero
    var jumpForYarn = false
    var yarnCenter: NSPoint?
    var yarnThread: NSPoint?
    var yarnDirection: CGFloat = 1
    var yarnAngle: CGFloat = 0
    var yarnFrame = NSRect.zero
    var yarnStarted: TimeInterval = 0
    var pullFrom = NSPoint.zero
    var pullTo = NSPoint.zero
    var followItem: NSMenuItem!
    var soundItem: NSMenuItem!
    var edgeItem: NSMenuItem!
    var lazyItem: NSMenuItem!
    var loginItem: NSMenuItem!
    var hideItem: NSMenuItem!
    var sizeItems: [NSMenuItem] = []

    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var panelSize: NSSize { NSSize(width: spriteWidth+16, height: spriteWidth*0.90+30) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["sound":true, "follow":true, "lazy":true, "edges":true, "size":170.0, "autoYarn":true])
        soundEnabled = defaults.bool(forKey: "sound")
        following = defaults.bool(forKey: "follow")
        lazy = defaults.bool(forKey: "lazy")
        edgeEnabled = defaults.bool(forKey: "edges")
        autoYarn = defaults.bool(forKey: "autoYarn")
        spriteWidth = max(100, min(260, CGFloat(defaults.double(forKey:"size"))))
        let names = ["walk0","walk1","walk2","walk3","loaf","curl","belly","side","stretch","sit","meow","dangle",
                     "jumpCrouch","jumpAir","jumpLand","yawnHalf","yawnWide","bite","swat","yarn"]
        for name in names { sprites[name] = Sprite(name: name) }
        guard sprites.count == names.count else {
            let alert = NSAlert()
            alert.messageText = "Bucky'nin çizimleri bulunamadı."
            alert.informativeText = "Kurulum klasöründeki Assets dosyalarını silmeden Bucky'yi yeniden kur."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        if let url = Bundle.main.url(forResource:"meow", withExtension:"wav") {
            sound = NSSound(contentsOf: url, byReference: false)
            sound?.volume = 0.65
        }

        panel = PetPanel(contentRect: NSRect(origin: .zero, size: panelSize),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        view.frame = NSRect(origin: .zero, size: panelSize)
        view.autoresizingMask = [.width, .height]
        view.pet = self
        view.width = spriteWidth
        panel.contentView = view
        toyPanel = PetPanel(contentRect:NSRect(x:0,y:0,width:1,height:1),
                            styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        toyPanel.isOpaque = false
        toyPanel.backgroundColor = .clear
        toyPanel.hasShadow = false
        toyPanel.isFloatingPanel = true
        toyPanel.level = .floating
        toyPanel.hidesOnDeactivate = false
        toyPanel.canHide = false
        toyPanel.isReleasedWhenClosed = false
        toyPanel.ignoresMouseEvents = true
        toyPanel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.canJoinAllApplications,.stationary,.ignoresCycle]
        toyView.autoresizingMask = [.width,.height]
        toyView.ball = sprites["yarn"]?.image
        toyPanel.contentView = toyView
        // A compact, monochrome status icon fits more easily beside long app menus.
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = status.button {
            if let paw = NSImage(systemSymbolName:"pawprint.fill",accessibilityDescription:"Bucky") {
                paw.isTemplate = true
                button.image = paw
                button.imagePosition = .imageOnly
            } else {
                button.title = "🐾"
            }
            button.toolTip = "Bucky"
        }
        buildMenu()
        status.menu = menu

        let visible = screen(at: NSEvent.mouseLocation).visibleFrame
        position = NSPoint(x: visible.maxX-panelSize.width-32, y: visible.minY)
        if let saved = defaults.string(forKey: "position") { position = NSPointFromString(saved) }
        position = clamped(position, in: screen(at: NSPoint(x: position.x+panelSize.width/2, y: position.y+panelSize.height/2)).visibleFrame)
        render("loaf")
        move(to: position)
        panel.orderFrontRegardless()
        until = now + 4
        lastTick = now
        lastMouseMove = now
        timer = Timer(timeInterval: 1.0/24.0, repeats: true) { [weak self] _ in self?.tick() }
        if let timer = timer { RunLoop.main.add(timer, forMode: .common) }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(self,selector:#selector(workspaceChanged(_:)),
                                    name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        workspaceCenter.addObserver(self,selector:#selector(workspaceChanged(_:)),
                                    name:NSWorkspace.didActivateApplicationNotification,object:nil)
        // The requested login feature is registered once. The OS remains in control of approval.
        if !defaults.bool(forKey:"loginAttempted") {
            defaults.set(true, forKey:"loginAttempted")
            if #available(macOS 13.0, *) {
                do { if SMAppService.mainApp.status == .notRegistered { try SMAppService.mainApp.register() } }
                catch { NSLog("Bucky login item: %@", String(describing:error)) }
            }
        }
        updateMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        stopToy()
        defaults.set(NSStringFromPoint(position), forKey:"position")
    }

    func screen(at point: NSPoint) -> NSScreen {
        return NSScreen.screens.first(where: { $0.frame.contains(point) })
            ?? NSScreen.main ?? NSScreen.screens[0]
    }
    func currentScreen() -> NSScreen {
        screen(at: NSPoint(x: position.x+panelSize.width/2, y: position.y+panelSize.height/2))
    }
    func clamped(_ p: NSPoint, in frame: NSRect) -> NSPoint {
        NSPoint(x: max(frame.minX, min(p.x, frame.maxX-panelSize.width)),
                y: max(frame.minY, min(p.y, frame.maxY-panelSize.height)))
    }
    func move(to point: NSPoint) {
        position = point
        panel.setFrameOrigin(NSPoint(x: point.x.rounded(), y: point.y.rounded()))
    }
    @objc func screensChanged(_ notification: Notification) {
        stopToy()
        ledge = nil
        pendingLedge = nil
        target = nil
        move(to: clamped(position, in: currentScreen().visibleFrame))
        calm()
    }

    @objc func workspaceChanged(_ notification: Notification) {
        // Reassert both transparent windows after the Space/activation transition,
        // without taking keyboard focus or revealing an intentionally hidden pet.
        for delay in [0.08, 0.48] {
            DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
                guard let self = self, !self.hidden else { return }
                if self.yarnCenter != nil { self.toyPanel.orderFrontRegardless() }
                self.panel.orderFrontRegardless()
            }
        }
    }

    func render(_ name: String, mirrored: Bool = false) {
        if pose != name || view.sprite == nil { pose = name; view.sprite = sprites[name] }
        view.flippedCat = mirrored
        view.sleepy = mood == .sleep || mood == .edge
        view.breathing = view.sleepy ? CGFloat(sin(now*2.3))*1.4 : 0
        view.needsDisplay = true
    }
    func calm() {
        stopToy()
        mood = .loaf
        target = nil
        until = now + Double.random(in: 3...8)
        render("loaf")
    }
    func nap(_ chosen: String? = nil, long: Bool = true) {
        stopToy()
        mood = .sleep
        target = nil
        pendingLedge = nil
        until = now + (long ? Double.random(in: 25...65) : 15)
        pose = chosen ?? ["loaf","curl","belly","side"].randomElement()!
        view.sprite = sprites[pose]
        render(pose)
    }
    func stretch() {
        stopToy()
        mood = .stretch
        until = now+2.8
        render("stretch", mirrored: facingRight)
    }
    func walk(to p: NSPoint, destination newDestination: Destination) {
        stopToy()
        target = p
        destination = newDestination
        mood = .walk
        animationClock = 0
        ledge = nil
        facingRight = p.x > position.x
    }
    func wander() {
        pendingLedge = nil
        let f = currentScreen().visibleFrame
        let left = CGFloat.random(in: 65...280) * (Bool.random() ? 1 : -1)
        let goal = clamped(NSPoint(x: position.x+left, y: f.minY), in: f)
        // If dropped elsewhere, Bucky strolls toward the bottom of the monitor.
        walk(to: goal, destination: .wander)
    }

    // Read only the geometry of normal on-screen windows; never capture pixels or content.
    func windowRects() -> [(id: CGWindowID, rect: NSRect, pid: pid_t)] {
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let entries = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first else { return [] }
        return entries.compactMap { entry in
            guard let layer = entry[kCGWindowLayer as String] as? NSNumber, layer.intValue == 0,
                  let number = entry[kCGWindowNumber as String] as? NSNumber,
                  let pid = entry[kCGWindowOwnerPID as String] as? NSNumber,
                  pid.int32Value != ProcessInfo.processInfo.processIdentifier,
                  let b = entry[kCGWindowBounds as String] as? [String: Any],
                  let x = b["X"] as? NSNumber, let y = b["Y"] as? NSNumber,
                  let w = b["Width"] as? NSNumber, let h = b["Height"] as? NSNumber,
                  w.doubleValue >= 260, h.doubleValue >= 130 else { return nil }
            let r = NSRect(x: CGFloat(x.doubleValue), y: primary.frame.maxY-CGFloat(y.doubleValue+h.doubleValue),
                           width: CGFloat(w.doubleValue), height: CGFloat(h.doubleValue))
            return (id: CGWindowID(number.uint32Value), rect: r, pid: pid_t(pid.int32Value))
        }
    }
    func ledgePosition(_ r: NSRect, offset: CGFloat) -> NSPoint? {
        let f = screen(at: NSPoint(x:r.midX,y:r.midY)).visibleFrame
        let hang = spriteWidth * 0.20
        let y = r.maxY - hang
        guard y >= f.minY, y+(sprites["dangle"]?.pixelsHigh ?? 263)*spriteWidth/350+20 < f.maxY,
              r.width > panelSize.width + 12 else { return nil }
        let x = min(r.maxX-panelSize.width-6, max(r.minX+6, r.minX+offset))
        let p = NSPoint(x:x,y:y)
        guard x >= f.minX, x+panelSize.width <= f.maxX else { return nil }
        return p
    }
    @discardableResult func seekLedge() -> Bool {
        guard edgeEnabled, let activePID = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
        for win in windowRects() where win.pid == activePID {
            let offset = max(10, win.rect.width-panelSize.width-28)
            if let goal = ledgePosition(win.rect, offset:offset) {
                walk(to:goal, destination:.perch)
                pendingLedge = Ledge(windowID:win.id, offset:offset)
                return true
            }
        }
        return false
    }
    func updateLedge() {
        guard let anchor = ledge else { return }
        guard let win = windowRects().first(where: { $0.id == anchor.windowID }),
              let goal = ledgePosition(win.rect, offset:anchor.offset) else {
            ledge = nil
            wander()
            return
        }
        move(to:goal)
    }

    // MARK: - Yawns, jumps and yarn play
    func startYawn(then next: YawnEnd = .calm) {
        stopToy()
        target=nil; ledge=nil; pendingLedge=nil
        mood = .yawn
        activityStart=now
        yawnEnd=next
        render("yawnHalf")
    }
    func tickYawn(_ t: TimeInterval) {
        let e=t-activityStart
        if e<0.40 { render("yawnHalf") }
        else if e<1.38 { render("yawnWide") }
        else if e<1.75 { render("yawnHalf") }
        else {
            switch yawnEnd {
            case .nap: nap()
            case .stretch: stretch()
            case .calm: calm()
            }
        }
    }

    func startJump(toward goal: NSPoint? = nil, forYarn: Bool = false) {
        if !forYarn { stopToy() }
        target=nil; ledge=nil; pendingLedge=nil
        jumpFrame = forYarn ? yarnFrame : currentScreen().visibleFrame
        jumpFrom=clamped(position,in:jumpFrame)
        let defaultDirection:CGFloat = position.x+panelSize.width/2 < jumpFrame.midX ? 1 : -1
        let suggested=NSPoint(x:position.x+defaultDirection*CGFloat.random(in:85...160),y:jumpFrame.minY)
        jumpTo=clamped(goal ?? suggested,in:jumpFrame)
        if forYarn { facingRight=yarnDirection>0 }
        else if abs(jumpTo.x-jumpFrom.x)>2 { facingRight=jumpTo.x>jumpFrom.x }
        jumpForYarn=forYarn
        activityStart=now
        mood = .jump
        render("jumpCrouch",mirrored:facingRight)
    }
    func tickJump(_ t: TimeInterval) {
        let phase=(t-activityStart)/1.10
        if phase<0.20 {
            render("jumpCrouch",mirrored:facingRight)
        } else if phase<0.80 {
            let p=CGFloat((phase-0.20)/0.60)
            let h=spriteWidth*0.44
            let x=jumpFrom.x+(jumpTo.x-jumpFrom.x)*p
            let y=jumpFrom.y+(jumpTo.y-jumpFrom.y)*p+4*h*p*(1-p)
            move(to:clamped(NSPoint(x:x,y:y),in:jumpFrame))
            render("jumpAir",mirrored:facingRight)
        } else if phase<1 {
            move(to:jumpTo)
            render("jumpLand",mirrored:facingRight)
        } else if jumpForYarn && yarnCenter != nil {
            move(to:jumpTo)
            mood = .swat
            activityStart=t
            render("swat",mirrored:facingRight)
        } else {
            calm()
        }
    }

    var yarnRadius: CGFloat { max(12,min(25,spriteWidth*0.095)) }
    func stopToy() {
        yarnCenter=nil; yarnThread=nil
        if toyPanel?.isVisible == true { toyPanel.orderOut(nil) }
    }
    func clampYarnX(_ x: CGFloat) -> CGFloat {
        max(yarnFrame.minX+yarnRadius+8,min(x,yarnFrame.maxX-yarnRadius-8))
    }
    func updateToy() {
        guard let center=yarnCenter, !hidden else {
            if toyPanel?.isVisible == true { toyPanel.orderOut(nil) }
            return
        }
        let end=yarnThread ?? center
        let pad=yarnRadius*1.5+12
        let rect=NSRect(x:min(center.x,end.x)-pad,y:min(center.y,end.y)-pad,
                        width:abs(center.x-end.x)+2*pad,height:abs(center.y-end.y)+2*pad)
        toyPanel.setFrame(rect,display:false)
        toyView.center=NSPoint(x:center.x-rect.minX,y:center.y-rect.minY)
        toyView.endpoint=NSPoint(x:end.x-rect.minX,y:end.y-rect.minY)
        toyView.radius=yarnRadius
        toyView.angle=yarnAngle
        toyView.needsDisplay=true
        if !toyPanel.isVisible {
            toyPanel.orderFrontRegardless()
            panel.orderFrontRegardless()
        }
    }
    func yarnGoal() -> NSPoint? {
        guard let ball=yarnCenter else { return nil }
        let x=yarnDirection>0 ? ball.x-panelSize.width-6 : ball.x+6
        return clamped(NSPoint(x:x,y:yarnFrame.minY),in:yarnFrame)
    }
    func shortThread() {
        guard let b=yarnCenter else { return }
        yarnThread=NSPoint(x:clampYarnX(b.x-yarnDirection*yarnRadius*2.5),
                           y:yarnFrame.minY+5)
    }
    func startYarn() {
        stopToy()
        let frame=currentScreen().visibleFrame
        guard frame.width>panelSize.width+100 else { startYawn(); return }
        yarnFrame=frame
        target=nil; ledge=nil; pendingLedge=nil
        let centerX=position.x+panelSize.width/2
        yarnDirection=centerX<frame.midX ? 1 : -1
        facingRight=yarnDirection>0
        let gap=panelSize.width/2+85
        var ballX=clampYarnX(centerX+yarnDirection*gap)
        if yarnDirection>0 { ballX=max(ballX,frame.minX+panelSize.width+16) }
        else { ballX=min(ballX,frame.maxX-panelSize.width-16) }
        yarnCenter=NSPoint(x:clampYarnX(ballX),y:frame.minY+yarnRadius+3)
        yarnAngle=0
        shortThread()
        yarnStarted=now
        animationClock=0
        mood = .chase
        render("jumpCrouch",mirrored:facingRight)
        updateToy()
    }
    func tickChase(_ t: TimeInterval, _ dt: TimeInterval) {
        guard var ball=yarnCenter else { calm(); return }
        if t-yarnStarted>0.35 {
            let oldX=ball.x
            ball.x=clampYarnX(ball.x+yarnDirection*CGFloat(dt)*94)
            yarnAngle -= (ball.x-oldX)/yarnRadius
            yarnCenter=ball
            shortThread()
        }
        guard let goal=yarnGoal() else { calm(); return }
        let dx=goal.x-position.x, dy=goal.y-position.y
        let d=hypot(dx,dy)
        // Once Bucky gets close, use the three dedicated pounce frames.
        if d<62 || t-yarnStarted>18 {
            startJump(toward:goal,forYarn:true)
            return
        }
        if t-yarnStarted<0.28 { render("jumpCrouch",mirrored:facingRight); return }
        if abs(dx)>2 { facingRight=dx>0 }
        let step=min(d,CGFloat(dt)*158)
        move(to:NSPoint(x:position.x+dx/d*step,y:position.y+dy/d*step))
        animationClock+=dt
        render("walk\(Int(animationClock*11)%4)",mirrored:facingRight)
    }
    func mouthPoint() -> NSPoint {
        let r=view.artworkRect
        let mouthFraction:CGFloat=facingRight ? 0.82 : 0.18
        return NSPoint(x:position.x+r.minX+r.width*mouthFraction,
                       y:position.y+r.minY+r.height*0.13)
    }
    func tickSwat(_ t: TimeInterval, _ dt: TimeInterval) {
        guard var ball=yarnCenter else { calm(); return }
        let e=t-activityStart
        if e<0.70 {
            render("swat",mirrored:facingRight)
            let old=ball.x
            ball.x=clampYarnX(ball.x+yarnDirection*CGFloat(dt)*22)
            yarnAngle -= (ball.x-old)/yarnRadius
            yarnCenter=ball
            shortThread()
        } else {
            mood = .unravel
            activityStart=t
            pullFrom=position
            pullTo=clamped(NSPoint(x:position.x-yarnDirection*spriteWidth*0.45,
                                   y:yarnFrame.minY),in:yarnFrame)
            render("bite",mirrored:facingRight)
            yarnThread=mouthPoint()
        }
    }
    func tickUnravel(_ t: TimeInterval) {
        guard yarnCenter != nil else { calm(); return }
        let p=min(1,max(0,CGFloat((t-activityStart)/1.8)))
        let ease=p*p*(3-2*p)
        move(to:NSPoint(x:pullFrom.x+(pullTo.x-pullFrom.x)*ease,y:pullTo.y))
        render("bite",mirrored:facingRight)
        yarnThread=mouthPoint()
        if p>=1 { mood = .bite; activityStart=t }
    }
    func tickBite(_ t: TimeInterval) {
        guard yarnCenter != nil else { calm(); return }
        render("bite",mirrored:facingRight)
        // Tiny jaw/body bob while Bucky holds the loose end in his mouth.
        view.breathing=CGFloat(sin((t-activityStart)*11))*1.1
        yarnThread=mouthPoint()
        if t-activityStart>4.2 {
            startYawn(then:lazy ? .nap : .calm)
        }
    }

    func chooseActivity() {
        let roll = Double.random(in:0...1)
        if roll < 0.12 {
            startYawn()
        } else if roll < 0.22 && autoYarn {
            startYarn()
        } else if roll < 0.32 {
            startJump()
        } else if roll < (lazy ? 0.72 : 0.48) {
            if edgeEnabled && Double.random(in:0...1) < 0.28 && seekLedge() { return }
            if Double.random(in:0...1)<0.65 { startYawn(then:.nap) } else { nap() }
        } else if roll < 0.80 {
            mood = .sit; until = now+Double.random(in:3...7); render("sit")
        } else if roll < 0.88 {
            stretch()
        } else {
            wander()
        }
    }

    func tick() {
        let t = now
        let dt = min(0.10, max(0, t-lastTick))
        lastTick = t
        if hidden { return }
        let mouse = NSEvent.mouseLocation
        let mouseMoved = hypot(mouse.x-lastMouse.x, mouse.y-lastMouse.y) > 2
        if mouseMoved { lastMouseMove=t; lastMouse=mouse }

        if !held {
            if following, t > followCooldown, mouseMoved,
                [.loaf,.walk,.sit,.follow].contains(mood) {
                let center = NSPoint(x:position.x+panelSize.width/2,y:position.y+45)
                let d = hypot(mouse.x-center.x, mouse.y-center.y)
                if d < 340 && d > 100 { mood = .follow; target=nil; ledge=nil; pendingLedge=nil }
            }
            switch mood {
            case .walk:
                if let goal = target {
                    let dx=goal.x-position.x, dy=goal.y-position.y
                    let d=hypot(dx,dy)
                    if d < 4 {
                        move(to:goal); target=nil
                        switch destination {
                        case .perch:
                            ledge=pendingLedge; pendingLedge=nil
                            mood = .edge; until=t+Double.random(in:35...80); render("dangle")
                        case .nap: nap()
                        case .wander:
                            if lazy && Bool.random() { nap() } else { calm() }
                        }
                    } else {
                        if abs(dx)>1 { facingRight=dx>0 }
                        let speed: CGFloat = abs(dy)>25 ? 115 : 63
                        let step=min(d,speed*CGFloat(dt))
                        move(to:NSPoint(x:position.x+dx/d*step,y:position.y+dy/d*step))
                        animationClock+=dt
                        render("walk\(Int(animationClock*7.3)%4)", mirrored:facingRight)
                    }
                } else { calm() }
            case .follow:
                let f=screen(at:mouse).visibleFrame
                let centerX=position.x+panelSize.width/2
                let offset:CGFloat=mouse.x>centerX ? -88 : 88
                let goal=clamped(NSPoint(x:mouse.x+offset-panelSize.width/2, y:mouse.y-54),in:f)
                let dx=goal.x-position.x,dy=goal.y-position.y
                let d=hypot(dx,dy)
                if t-lastMouseMove>1.9 || d<7 {
                    calm(); followCooldown=t+5
                } else {
                    if abs(dx)>1 { facingRight=dx>0 }
                    let step=min(d,105*CGFloat(dt))
                    move(to:NSPoint(x:position.x+dx/d*step,y:position.y+dy/d*step))
                    animationClock+=dt
                    render("walk\(Int(animationClock*8)%4)", mirrored:facingRight)
                }
            case .edge:
                render("dangle")
                if t-lastLedgePoll>1 { lastLedgePoll=t; updateLedge() }
                if t>until { ledge=nil; wander() }
            case .sleep:
                render(pose)
                if t>until { startYawn(then:.stretch) }
            case .jump: tickJump(t)
            case .yawn: tickYawn(t)
            case .chase: tickChase(t,dt)
            case .swat: tickSwat(t,dt)
            case .unravel: tickUnravel(t)
            case .bite: tickBite(t)
            case .stretch, .meow, .sit, .loaf:
                if t>until { chooseActivity() }
            case .held: break
            }
        }
        updateToy()

        // Transparent pixels pass clicks through to the application underneath.
        if held {
            panel.ignoresMouseEvents=false
        } else {
            let local=NSPoint(x:mouse.x-panel.frame.minX,y:mouse.y-panel.frame.minY)
            panel.ignoresMouseEvents = !view.hitsCat(local)
        }
    }

    func beginHold() {
        stopToy()
        held=true; dragged=false; holdStart=NSEvent.mouseLocation
        holdOffset=NSPoint(x:holdStart.x-position.x,y:holdStart.y-position.y)
        target=nil; ledge=nil; pendingLedge=nil
        panel.ignoresMouseEvents=false
    }
    func drag() {
        guard held else { return }
        let m=NSEvent.mouseLocation
        if hypot(m.x-holdStart.x,m.y-holdStart.y)>4 { dragged=true }
        if dragged {
            mood = .held; render("loaf")
            let goal=NSPoint(x:m.x-holdOffset.x,y:m.y-holdOffset.y)
            move(to:clamped(goal,in:screen(at:m).visibleFrame))
        }
    }
    func endHold() {
        guard held else { return }
        held=false
        followCooldown=now+8
        if dragged {
            defaults.set(NSStringFromPoint(position),forKey:"position")
            nap("loaf",long:false)
        } else { meow() }
    }
    func meow() {
        stopToy()
        mood = .meow; target=nil; ledge=nil; pendingLedge=nil; until=now+1.15
        render("meow")
        if soundEnabled { sound?.stop(); sound?.play() }
    }

    func item(_ name:String,_ selector:Selector) -> NSMenuItem {
        let i=NSMenuItem(title:name,action:selector,keyEquivalent:"")
        i.target=self
        menu.addItem(i)
        return i
    }
    func buildMenu() {
        menu.autoenablesItems=false
        let header=NSMenuItem(title:"Bucky 🐾",action:nil,keyEquivalent:"")
        header.isEnabled=false; menu.addItem(header)
        menu.addItem(.separator())
        _=item("Miyavlat",#selector(menuMeow))
        _=item("Biraz dolaş",#selector(menuWalk))
        _=item("Zıpla",#selector(menuJump))
        _=item("İp yumağı at 🧶",#selector(menuYarn))
        _=item("Kocaman esne",#selector(menuYawn))
        _=item("Pencere kenarında uyu",#selector(menuEdge))
        let sleepItem=NSMenuItem(title:"Uyku pozları",action:nil,keyEquivalent:"")
        let sleepMenu=NSMenu()
        for (label,name) in [("Rastgele","random"),("Somun gibi","loaf"),("Kıvrılarak","curl"),("Göbek yukarı","belly"),("Yan yatış","side"),("Patileri uzat","stretch")] {
            let i=NSMenuItem(title:label,action:#selector(menuSleep(_:)),keyEquivalent:"")
            i.target=self; i.representedObject=name; sleepMenu.addItem(i)
        }
        sleepItem.submenu=sleepMenu; menu.addItem(sleepItem)
        menu.addItem(.separator())
        lazyItem=item("Uykucu mod",#selector(toggleLazy))
        autoYarnItem=item("Kendi kendine iple oynasın",#selector(toggleAutoYarn))
        followItem=item("İmlece merak duysun",#selector(toggleFollow))
        edgeItem=item("Pencere kenarlarına çık",#selector(toggleEdges))
        soundItem=item("Miyavlama sesi",#selector(toggleSound))
        let sizeItem=NSMenuItem(title:"Boyut",action:nil,keyEquivalent:"")
        let sizeMenu=NSMenu()
        for (name,value) in [("Küçük",120.0),("Normal",170.0),("Kocaman",230.0)] {
            let i=NSMenuItem(title:name,action:#selector(changeSize(_:)),keyEquivalent:"")
            i.target=self; i.representedObject=NSNumber(value:value); sizeMenu.addItem(i); sizeItems.append(i)
        }
        sizeItem.submenu=sizeMenu; menu.addItem(sizeItem)
        menu.addItem(.separator())
        loginItem=item("Mac açılınca başlat",#selector(toggleLogin))
        hideItem=item("Bucky'yi gizle",#selector(toggleHidden))
        _=item("Bucky'yi kapat",#selector(quit))
    }
    func updateMenu() {
        lazyItem.state=lazy ? .on : .off
        autoYarnItem.state=autoYarn ? .on : .off
        followItem.state=following ? .on : .off
        edgeItem.state=edgeEnabled ? .on : .off
        soundItem.state=soundEnabled ? .on : .off
        for i in sizeItems {
            let value=(i.representedObject as? NSNumber)?.doubleValue ?? 0
            i.state=abs(CGFloat(value)-spriteWidth)<1 ? .on : .off
        }
        if #available(macOS 13.0, *) {
            switch SMAppService.mainApp.status {
            case .enabled:
                loginItem.title="Mac açılınca başlat"; loginItem.state = .on
            case .requiresApproval:
                loginItem.title="Mac açılınca başlat (onay gerekli)"; loginItem.state = .mixed
            default:
                loginItem.title="Mac açılınca başlat"; loginItem.state = .off
            }
        } else { loginItem.isEnabled=false }
        hideItem.title=hidden ? "Bucky'yi göster" : "Bucky'yi gizle"
    }
    func showPet() { if hidden { hidden=false; panel.orderFrontRegardless(); updateMenu() } }
    @objc func menuMeow() { showPet(); meow() }
    @objc func menuWalk() { showPet(); wander() }
    @objc func menuJump() { showPet(); startJump() }
    @objc func menuYarn() { showPet(); startYarn() }
    @objc func menuYawn() { showPet(); startYawn() }
    @objc func menuEdge() {
        showPet()
        if !seekLedge() { nap("side") }
    }
    @objc func menuSleep(_ sender:NSMenuItem) {
        showPet(); ledge=nil; pendingLedge=nil
        let name=sender.representedObject as? String ?? "random"
        nap(name=="random" ? nil : name)
    }
    @objc func toggleLazy() { lazy.toggle(); defaults.set(lazy,forKey:"lazy"); updateMenu() }
    @objc func toggleAutoYarn() { autoYarn.toggle(); defaults.set(autoYarn,forKey:"autoYarn"); updateMenu() }
    @objc func toggleFollow() {
        following.toggle()
        if !following && mood == .follow { calm() }
        defaults.set(following,forKey:"follow"); updateMenu()
    }
    @objc func toggleEdges() {
        edgeEnabled.toggle()
        if !edgeEnabled && (mood == .edge || pendingLedge != nil) { ledge=nil; wander() }
        defaults.set(edgeEnabled,forKey:"edges"); updateMenu()
    }
    @objc func toggleSound() { soundEnabled.toggle(); defaults.set(soundEnabled,forKey:"sound"); if !soundEnabled { sound?.stop() }; updateMenu() }
    @objc func changeSize(_ sender:NSMenuItem) {
        guard let value=sender.representedObject as? NSNumber else { return }
        spriteWidth=CGFloat(value.doubleValue)
        defaults.set(Double(spriteWidth),forKey:"size")
        panel.setContentSize(panelSize); view.width=spriteWidth
        ledge=nil; pendingLedge=nil; target=nil; move(to:clamped(position,in:currentScreen().visibleFrame)); calm(); updateMenu()
    }
    @objc func toggleHidden() {
        hidden.toggle()
        if hidden { stopToy(); panel.orderOut(nil) } else { panel.orderFrontRegardless(); calm() }
        updateMenu()
    }
    @objc func toggleLogin() {
        if #available(macOS 13.0, *) {
            do {
                switch SMAppService.mainApp.status {
                case .enabled: try SMAppService.mainApp.unregister()
                case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
                default: try SMAppService.mainApp.register()
                }
            } catch {
                let a=NSAlert()
                a.messageText="Otomatik açılış için izin gerekiyor."
                a.informativeText="Sistem Ayarları → Genel → Giriş Öğeleri bölümünden Bucky'yi ekleyebilirsin."
                a.addButton(withTitle:"Ayarları aç"); a.addButton(withTitle:"Kapat")
                if a.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        updateMenu()
    }
    @objc func quit() { NSApp.terminate(nil) }
}

let app=NSApplication.shared
private let controller=PetController()
app.setActivationPolicy(.accessory)
app.delegate=controller
app.run()
