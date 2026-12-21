import Cocoa

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element,name as CFString,&value) == .success else { return nil }
    return value
}

private func frameOf(_ element: AXUIElement, range: AXValue? = nil) -> CGRect? {
    var result: CFTypeRef?
    if let range {
        AXUIElementCopyParameterizedAttributeValue(element,kAXBoundsForRangeParameterizedAttribute as CFString,range,&result)
    } else {
        result = attribute(element,"AXFrame")
    }
    var frame = CGRect.zero
    if let result, CFGetTypeID(result) == AXValueGetTypeID() {
        guard AXValueGetValue(result as! AXValue,.cgRect,&frame) else { return nil }
    } else {
        guard range == nil, let position = attribute(element,kAXPositionAttribute),
              let size = attribute(element,kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue,.cgPoint,&frame.origin),
              AXValueGetValue(size as! AXValue,.cgSize,&frame.size) else { return nil }
    }
    guard frame.height > 0 else { return nil }
    frame.origin.y = NSScreen.screens[0].frame.maxY-frame.maxY
    return frame
}

// Track a document element or character range rather than integrating wheel deltas.
// The latter drift with acceleration, inertia, scroll limits and keyboard navigation.
struct DocumentAnchor {
    let target: AXUIElement
    let range: AXValue?
    let viewport: AXUIElement
    let origin: CGPoint

    static func locate(pid:pid_t, point:CGPoint) -> DocumentAnchor? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.08)
        var hit: AXUIElement?
        var location = CGPoint(x:point.x,y:NSScreen.screens[0].frame.maxY-point.y)
        guard AXUIElementCopyElementAtPosition(app,Float(location.x),Float(location.y),&hit) == .success,
              var element = hit, let position = AXValueCreate(.cgPoint,&location) else { return nil }
        var candidate: (AXUIElement,AXValue?,CGRect)?
        var viewport: AXUIElement?
        for _ in 0..<16 {
            let role = attribute(element,kAXRoleAttribute) as? String
            if role == "AXScrollArea" || role == "AXWebArea" {
                viewport = element
                if role == "AXScrollArea" { break }
            }
            if candidate?.1 == nil {
                var range: CFTypeRef?
                if AXUIElementCopyParameterizedAttributeValue(element,kAXRangeForPositionParameterizedAttribute as CFString,position,&range) == .success,
                   let range, CFGetTypeID(range) == AXValueGetTypeID(),
                   let rect = frameOf(element,range:(range as! AXValue)) {
                    candidate = (element,(range as! AXValue),rect)
                } else if candidate == nil, role != "AXWebArea", let rect = frameOf(element) {
                    candidate = (element,nil,rect)
                }
            }
            guard let parent = attribute(element,kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            element = parent as! AXUIElement
        }
        guard let (target,range,rect) = candidate, let viewport, frameOf(viewport) != nil else { return nil }
        return DocumentAnchor(target:target,range:range,viewport:viewport,origin:rect.origin)
    }

    func sample() -> (delta:CGPoint,visible:Bool)? {
        guard let rect = frameOf(target,range:range), let clip = frameOf(viewport) else { return nil }
        return Self.displacement(origin:origin,rect:rect,clip:clip)
    }

    static func displacement(origin:CGPoint,rect:CGRect,clip:CGRect) -> (delta:CGPoint,visible:Bool) {
        (CGPoint(x:rect.minX-origin.x,y:rect.minY-origin.y),clip.intersects(rect))
    }
}

final class PinButton: NSButton {
    var moved: (() -> Void)?
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func mouseDown(with event:NSEvent) {
        guard let window else { return }
        let start = NSEvent.mouseLocation, origin = window.frame.origin
        var dragged = false
        while let e = window.nextEvent(matching:[.leftMouseDragged,.leftMouseUp]) {
            if e.type == .leftMouseUp { break }
            let p = NSEvent.mouseLocation
            if hypot(p.x-start.x,p.y-start.y)>3 { dragged = true }
            if dragged {
                window.setFrameOrigin(CGPoint(x:origin.x+p.x-start.x,y:origin.y+p.y-start.y))
            }
        }
        if dragged { moved?() } else { performClick(nil) }
    }
}

extension Companion {
    func collapse(_ title:String) {
        guard !collapsed,let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        collapsed = true
        let button = PinButton(title:"",target:self,action:#selector(restore))
        button.image = NSImage(systemSymbolName:"bubble.left.fill",accessibilityDescription:"Restore note")
        button.contentTintColor = .white
        button.isBordered = false
        button.toolTip = title.isEmpty ? "Restore note" : title
        button.wantsLayer = true
        button.layer?.cornerRadius = 18
        button.layer?.backgroundColor = NSColor(srgbRed:0.48,green:0.12,blue:0.24,alpha:1).cgColor
        button.moved = { [weak self] in
            guard let self else { return }
            self.pinPoint = self.tab.frame.origin
            self.bindPin(at:CGPoint(x:self.tab.frame.midX,y:self.tab.frame.midY))
        }
        tab.contentView = button
        tab.level = .floating
        tab.isOpaque = false
        tab.backgroundColor = .clear
        tab.hasShadow = true
        tab.hidesOnDeactivate = false
        tab.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        let boundary = source?.intersection(area) ?? area
        let bounds = boundary.width > 50 && boundary.height > 50 ? boundary : area
        if let pinPoint, !area.contains(pinPoint) { self.pinPoint = nil }
        if pinPoint == nil {
            var point = CGPoint(x:bounds.maxX-44,y:bounds.midY-18)
            let others = NSApp.windows.filter { $0 !== tab && $0.isVisible && $0.contentView is PinButton }
            for slot in 0..<max(1,Int(bounds.height/42)) {
                let offset = CGFloat((slot+1)/2 * (slot%2 == 0 ? 42 : -42))
                point.y = bounds.midY-18+offset
                if !others.contains(where: { $0.frame.insetBy(dx:-2,dy:-2).contains(CGPoint(x:point.x+18,y:point.y+18)) }) { break }
            }
            pinPoint = point
        }
        guard let point = pinPoint else { return }
        let end = CGRect(origin:point,size:CGSize(width:36,height:36))
        let start = CGRect(x:panel.frame.midX-18,y:panel.frame.midY-18,width:36,height:36)
        tab.setFrame(start,display:true)
        tab.orderFrontRegardless()
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.0 : 0.23
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            panel.animator().alphaValue = 0
            tab.animator().setFrame(end,display:true)
        } completionHandler: { [weak self] in
            guard let self,self.collapsed else { return }
            self.panel.orderOut(nil)
            self.panel.alphaValue = 1
            DispatchQueue.main.async { LinkOverlay.shared.refresh() }
            if self.document == nil { self.bindPin(at:self.anchor) } else { self.startTracking() }
        }
    }

    func bindPin(at point:CGPoint) {
        guard let sourcePID else { return }
        document = DocumentAnchor.locate(pid:sourcePID,point:point)
        startTracking()
    }

    func startTracking() {
        tracking?.invalidate()
        guard document != nil,collapsed else { return }
        tracking = Timer.scheduledTimer(withTimeInterval:0.10,repeats:true) { [weak self] timer in
            guard let self,self.collapsed,let base = self.pinPoint else { timer.invalidate(); return }
            guard let app = NSWorkspace.shared.frontmostApplication, self.sourcePID == axPID(app, at: base) else {
                if self.tab.isVisible { self.tab.orderOut(nil) }
                return
            }
            guard let sample = self.document?.sample() else {
                if self.tab.isVisible { self.tab.orderOut(nil) }
                return
            }
            if !sample.visible {
                if self.tab.isVisible { self.tab.orderOut(nil) }
                return
            }
            let next = CGPoint(x:base.x+sample.delta.x,y:base.y+sample.delta.y)
            if self.tab.frame.origin != next { self.tab.setFrameOrigin(next) }
            if !self.tab.isVisible { self.tab.orderFrontRegardless() }
        }
    }

    @objc func restore() {
        tracking?.invalidate()
        collapsed = false
        tab.orderOut(nil)
        panel.alphaValue = 1
        if let area = tab.screen?.visibleFrame, let pinPoint {
            let center = tab.frame.midY
            let x = pinPoint.x < area.midX ? tab.frame.maxX+6 : tab.frame.minX-panel.frame.width-6
            panel.setFrameOrigin(CGPoint(x:max(area.minX,min(area.maxX-panel.frame.width,x)),
                                        y:max(area.minY,min(area.maxY-panel.frame.height,center-panel.frame.height/2))))
            panel.manual = true
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
        LinkOverlay.shared.refresh()
    }
}
