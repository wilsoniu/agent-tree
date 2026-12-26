import SwiftUI
import AppKit

/// SwiftUI owns the selection and data. The camera, hit testing and card caches
/// live in a single drawing view so scrolling never republishes the dashboard.
struct Graph: NSViewRepresentable {
    let nodes:[Agent]
    let enabled:Bool
    let selected:String?
    let inspect:(String)->Void
    @Binding var folded:Set<String>
    let fit:Int
    let zoom:Int
    var actual:Int = 0
    var percent:((Int)->Void)? = nil
    var focusID:String? = nil
    var allNodes:[Agent] = []
    func makeNSView(context: Context) -> TreeSurface {
        let surface=TreeSurface(frame:.zero)
        surface.wantsLayer=true
        surface.layerContentsRedrawPolicy = .onSetNeedsDisplay
        return surface
    }
    func updateNSView(_ view:TreeSurface, context:Context){view.sync(self)}
    static func dismantleNSView(_ view:TreeSurface, coordinator:()){view.stop()}
}

private struct CardBitmap {
    let image:CGImage
    let size:CGSize
}
private struct LinkKey:Equatable {
    let id:String
    let parent:String?
}

final class TreeSurface:NSView {
    private var layoutMap=StableLayout()
    private var structure=[LinkKey]()
    private var rows=[String:Agent]()
    private var order=[String]()
    private var counts=[String:Int]()
    private var folds=Set<String>()
    private var allEdges=CGMutablePath()
    private var highlighted=Set<String>()
    private var selectedID:String?
    private var pointerID:String?
    private var focusID:String?
    private var onInspect:((String)->Void)?
    private var onFold:((String)->Void)?
    private var onPercent:((Int)->Void)?
    private var fitToken=0, zoomToken=0, actualToken=0
    private var rootID:String?
    private var lanes=4
    private var wantsFirstFit=true
    private var active=true
    private var grabPoint:CGPoint?
    private var startOrigin=CGPoint.zero
    private var didDrag=false
    private var pendingInspect: DispatchWorkItem?
    private var pressedID:String?
    private var lastCard:String?
    private var tracking:NSTrackingArea?
    private var elapsedTimer:Timer?
    private var ticking=[String]()
    private var origin=CGPoint.zero
    private var zoom:CGFloat=1
    private var pixels:CGFloat=1
    private var style=CardStyle(ink:CanvasInk(dark:false),zoom:1,backingScale:1)
    private var images=[String:CardBitmap]()
    private var lastLocaleTitle: String?
    private var dotTile:CGImage?
    private var lastPercent=0
    // Use the last sharp backing for the duration of a continuous pinch.
    // Once the gesture ends each visible card is drawn at the exact new DPI.
    private var pinching=false
    private var finishPinch:DispatchWorkItem?
    private func trackMagnification(_ event:NSEvent) {
        let finished=event.phase.contains(.ended) || event.phase.contains(.cancelled)
        finishPinch?.cancel()
        pinching = !finished
        if finished {needsDisplay=true;return}
        let done=DispatchWorkItem { [weak self] in
            guard let self, self.pinching else{return}
            self.pinching=false;self.needsDisplay=true
        }
        finishPinch=done
        DispatchQueue.main.asyncAfter(deadline:.now()+0.10,execute:done)
    }
    private var focusedID:String?
    override var isFlipped:Bool{true}
    override var isOpaque:Bool{true}
    override var acceptsFirstResponder:Bool{true}

    func sync(_ state:Graph) {
        let localeTitle = tr("Main agent", "主 Agent")
        if lastLocaleTitle != localeTitle {
            lastLocaleTitle = localeTitle
            images.removeAll(keepingCapacity: true)
            needsDisplay = true
        }
        onInspect=state.inspect
        let binding=state.$folded
        onFold={ id in
            var value=binding.wrappedValue
            if !value.insert(id).inserted{value.remove(id)}
            binding.wrappedValue=value
        }
        onPercent=state.percent
        let source=state.allNodes.isEmpty ? state.nodes:state.allNodes
        let keys=source.map{LinkKey(id:$0.id,parent:$0.parentId)}
        let ids=state.nodes.map(\.id)
        let newRoot=source.first{$0.parentId==nil}?.id
        let initial=rootID != newRoot
        let changed=structure != keys
        let visibleChanged=ids != order
        let wasActive=active
        active=state.enabled
        if initial {
            pendingInspect?.cancel();pressedID=nil;lastCard=nil
            rootID=newRoot; images.removeAll();pointerID=nil;focusedID=nil
            wantsFirstFit=true
        }
        if changed {
            structure=keys
            counts=[:]
            for key in keys { if let p=key.parent{counts[p,default:0]+=1} }
        }
        let oldRows=rows
        rows=Dictionary(uniqueKeysWithValues:state.nodes.map{($0.id,$0)})
        order=ids
        if changed || visibleChanged || folds != state.folded {
            folds=state.folded
            images.removeAll(keepingCapacity:true)
            if changed { rebuildGeometry() } else { route() }
            needsDisplay=true
        } else {
            for item in state.nodes where oldRows[item.id] != item {
                images[item.id]=nil
                invalidate(item.id)
            }
        }
        if selectedID != state.selected || changed || visibleChanged {
            selectedID=state.selected
            if let id=pointerID,rows[id]==nil{pointerID=nil}
            updateTrace()
        }
        if !initial && fitToken != state.fit{center(initial:false)}
        if !initial && actualToken != state.actual {adjust(1,at:mid)}
        if !initial && zoomToken != state.zoom {
            adjust(zoom+CGFloat(state.zoom-zoomToken)*0.1,at:mid)
        }
        if focusID != state.focusID{
            focusID=state.focusID
            if let id=focusID { locate(id) }
        }
        if active != wasActive {needsDisplay=true}
        fitToken=state.fit;zoomToken=state.zoom;actualToken=state.actual
        ticking=state.nodes.filter{$0.status=="inProgress" && $0.startedAt>0}.map(\.id)
        scheduleClock()
    }
    private var mid:CGPoint {CGPoint(x:bounds.midX,y:bounds.midY)}
    private func rebuildGeometry() {
        guard let id=rootID else {return}
        guard bounds.width>50,bounds.height>60 else{wantsFirstFit=true;return}
        var children=[String:[String]]()
        for key in structure {if let p=key.parent{children[p,default:[]].append(key.id)}}
        if wantsFirstFit{
            lanes=max(1,min(8,Int((bounds.width-12)/240)))
            // A large, wide tree benefits from balancing a fifth or sixth column.
            if structure.count>28 && (children[id]?.count ?? 0)>2 {
                let target=sqrt(CGFloat(structure.count-1)*75*bounds.width / (286*max(200,bounds.height-92)))
                lanes=max(2,min(8,Int(target.rounded())))
            }
        }
        layoutMap.update(root:id,children:children,lanes:lanes)
        route()
        if wantsFirstFit {wantsFirstFit=false;center(initial:true)}
    }
    private func route(){
        let p=CGMutablePath()
        for id in order { if let path=layoutMap.links[id] { p.addPath(path) } }
        allEdges=p
    }
    override func setFrameSize(_ newSize:NSSize){
        super.setFrameSize(newSize)
        if wantsFirstFit && rootID != nil {rebuildGeometry()}
        needsDisplay=true
    }
    override func layout(){
        super.layout()
        if wantsFirstFit {rebuildGeometry()}
    }
    private func center(initial:Bool) {
        let size=layoutMap.size
        guard size.width>0,size.height>0,bounds.width>0,bounds.height>0 else{return}
        let ratio=min((bounds.width-18)/size.width,(bounds.height-34)/size.height)
        let value=min(1,max(initial ? 0.81:0.08,ratio))
        zoom=(value*100).rounded(.down)/100
        origin=CGPoint(x:max(9,(bounds.width-size.width*zoom)/2), y:max(17,(bounds.height-size.height*zoom)/2))
        updateCamera()
    }
    private func adjust(_ target:CGFloat,at point:CGPoint){
        let value=max(0.08,min(5,target))
        guard abs(value-zoom)>0.0001 else{return}
        let ratio=value/zoom
        origin=CGPoint(x:point.x+(origin.x-point.x)*ratio,y:point.y+(origin.y-point.y)*ratio)
        zoom=value
        updateCamera()
    }
    private func updateCamera(){
        let value=Int((zoom*100).rounded())
        if lastPercent != value{
            lastPercent=value
            if let onPercent{
                DispatchQueue.main.async{[weak self] in if self?.lastPercent==value{onPercent(value)}}
            }
        }
        needsDisplay=true
    }
    private func locate(_ id:String){
        guard let b=layoutMap.boxes[id] else{return}
        origin=CGPoint(x:mid.x-b.midX*zoom,y:mid.y-b.midY*zoom)
        needsDisplay=true
    }
    private func invalidate(_ id:String) {
        if let b=layoutMap.boxes[id] {setNeedsDisplay(screen(b).insetBy(dx:-4,dy:-4))}
    }
    private func snap(_ x:CGFloat)->CGFloat{(x*pixels).rounded()/pixels}
    private func screen(_ b:CGRect)->CGRect{
        CGRect(x:snap(origin.x+b.minX*zoom),y:snap(origin.y+b.minY*zoom),width:snap(b.width*zoom),height:snap(b.height*zoom))
    }
    private func world(_ p:CGPoint)->CGPoint{CGPoint(x:(p.x-origin.x)/zoom,y:(p.y-origin.y)/zoom)}
    private func hit(_ p:CGPoint)->String?{
        let q=world(p)
        return order.first{layoutMap.boxes[$0]?.contains(q)==true}
    }
    private func updateTrace() {
        var next=Set<String>()
        var id=pointerID ?? focusedID ?? selectedID
        while let key=id, next.insert(key).inserted {id=rows[key]?.parentId}
        if next != highlighted {
            let affected=next.symmetricDifference(highlighted)
            highlighted=next
            for key in affected {
                invalidate(key)
                if let edge=layoutMap.links[key] { setNeedsDisplay(screen(edge.boundingBoxOfPath).insetBy(dx:-5,dy:-5)) }
            }
        }
    }
    private func scheduleClock(){
        if !active || ticking.isEmpty || window==nil {stop();return}
        if elapsedTimer != nil{return}
        let timer=Timer(timeInterval:1,repeats:true){[weak self] _ in
            guard let s=self, s.zoom>=0.48, s.window?.occlusionState.contains(.visible)==true else{return}
            for id in s.ticking {
                guard let b=s.layoutMap.boxes[id] else{continue}
                let area=s.screen(CGRect(x:b.minX+6,y:b.minY+46,width:57,height:19))
                if area.intersects(s.bounds){s.setNeedsDisplay(area)}
            }
        }
        timer.tolerance=0.1
        RunLoop.main.add(timer,forMode:.common)
        elapsedTimer=timer
    }
    func stop(){elapsedTimer?.invalidate();elapsedTimer=nil;if window == nil || !active{pendingInspect?.cancel();finishPinch?.cancel()}}
    override func viewDidMoveToWindow(){super.viewDidMoveToWindow();scheduleClock()}
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();needsDisplay=true}
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();needsDisplay=true}

    // Per-node cache: one raster per *actual* on-screen backing size. A changed
    // zoom/DPI/theme never reuses a smaller texture. Live clocks stay separate.
    private func bitmap(_ n:Agent,_ rect:CGRect,w:CGFloat)->CardBitmap?{
        if let prior=images[n.id] {
            let ratio=rect.width/max(1,prior.size.width)
            if rect.size==prior.size || (pinching && ratio>0.66 && ratio<1.45){return prior}
        }
        let width=Int((rect.width*pixels).rounded()),height=Int((rect.height*pixels).rounded())
        guard width>0,height>0,width*height<=3_000_000,
              let b=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else{return nil}
        b.translateBy(x:0,y:CGFloat(height));b.scaleBy(x:pixels,y:-pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(cgContext:b,flipped:true)
        style.paint(n,in:b,width:w,count:counts[n.id] ?? 0,folded:folds.contains(n.id))
        NSGraphicsContext.restoreGraphicsState()
        guard let image=b.makeImage() else{return nil}
        let entry=CardBitmap(image:image,size:rect.size)
        images[n.id]=entry
        return entry
    }
    private func grid(_ c:CGContext,dirty:CGRect){
        if dotTile==nil {
            let size=Int((20*pixels).rounded())
            if let b=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) {
                b.setFillColor(style.ink.grid.cgColor)
                let side=max(1,(pixels*1.3).rounded())
                b.fillEllipse(in:CGRect(x:0,y:0,width:side,height:side));dotTile=b.makeImage()
            }
        }
        if let tile=dotTile,dirty.width>1{
            c.draw(tile,in:CGRect(x:snap(origin.x.truncatingRemainder(dividingBy:20)),y:snap(origin.y.truncatingRemainder(dividingBy:20)),width:20,height:20),byTiling:true)
        }
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let c=NSGraphicsContext.current?.cgContext else{return}
        let dark=effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let device=max(1,abs(c.convertToDeviceSpace(CGSize(width:1,height:1)).width))
        if style.z != zoom || style.ink.dark != dark || device != pixels{
            if device != pixels || style.ink.dark != dark{dotTile=nil}
            pixels=device
            style=CardStyle(ink:CanvasInk(dark:dark),zoom:zoom,backingScale:device)
            if !pinching || dotTile==nil { images.removeAll(keepingCapacity:true) }
        }
        let ink=style.ink
        c.setFillColor(ink.field.cgColor);c.fill(dirtyRect)
        guard active else{return}
        c.interpolationQuality = .none
        grid(c,dirty:dirtyRect)
        c.saveGState()
        c.translateBy(x:snap(origin.x),y:snap(origin.y));c.scaleBy(x:zoom,y:zoom)
        c.setLineCap(.round);c.setLineJoin(.round)
        c.setLineWidth(max(1.1,1/zoom));c.setStrokeColor(ink.link.cgColor)
        c.addPath(allEdges);c.strokePath()
        if !highlighted.isEmpty{
            c.setLineWidth(max(1.8,1.5/zoom));c.setStrokeColor(ink.trace.cgColor)
            for id in highlighted{ if let p=layoutMap.links[id]{c.addPath(p)} }
            c.strokePath()
        }
        c.restoreGState()
        let now=Date()
        let cacheLimit=max(4,Int(24_000_000 / max(1,StableLayout.cardWidth*StableLayout.cardHeight*zoom*zoom*pixels*pixels)))
        if images.count>cacheLimit{
            let keep=bounds.insetBy(dx:-20,dy:-20)
            images=images.filter{ entry in layoutMap.boxes[entry.key].map{screen($0).intersects(keep)} ?? false }
        }
        for id in order {
            guard let b=layoutMap.boxes[id] else{continue}
            let r=screen(b)
            guard r.insetBy(dx:-3,dy:-3).intersects(dirtyRect),needsToDraw(r.insetBy(dx:-3,dy:-3)),let n=rows[id] else{continue}
            c.saveGState();c.translateBy(x:r.minX,y:r.minY)
            if let image=bitmap(n,r,w:b.width) {
                c.saveGState()
                c.translateBy(x:0,y:r.height);c.scaleBy(x:1,y:-1)
                if image.size != r.size {c.interpolationQuality = .low}
                c.draw(image.image,in:CGRect(origin:.zero,size:r.size))
                c.restoreGState()
            } else {
                style.paint(n,in:c,width:b.width,count:counts[id] ?? 0,folded:folds.contains(id))
            }
            if n.status=="inProgress",zoom>=0.48 {style.clock(n,at:now)}
            if highlighted.contains(id) || id==selectedID {
                let key=id==pointerID || id==selectedID || id==focusedID
                let rr=CGRect(origin:.zero,size:r.size).insetBy(dx:-0.5,dy:-0.5)
                c.setStrokeColor(ink.selection.withAlphaComponent(key ? 1:0.65).cgColor)
                c.setLineWidth(key ? 2:1.2)
                c.addPath(CGPath(roundedRect:rr,cornerWidth:zoom*7.5,cornerHeight:zoom*7.5,transform:nil))
                c.strokePath()
            }
            c.restoreGState()
        }
    }
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let old=tracking{removeTrackingArea(old)}
        let area=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited],owner:self,userInfo:nil)
        addTrackingArea(area); tracking=area
    }
    private func local(_ event:NSEvent)->CGPoint{convert(event.locationInWindow,from:nil)}
    private func hover(_ id:String?){
        guard pointerID != id else{return}
        pointerID=id
        if let id,let n=rows[id] {
            NSCursor.pointingHand.set()
            toolTip=[n.title+" · "+n.state,n.path,n.task,n.activity,tr("Click for details · Double-click to open in Codex", "单击查看详情 · 双击在 Codex 中打开")].filter{!$0.isEmpty}.joined(separator:"\n")
        }else{NSCursor.openHand.set();toolTip=nil}
        updateTrace()
    }
    override func mouseMoved(with event:NSEvent){if active && grabPoint==nil{hover(hit(local(event)))}}
    override func mouseExited(with event:NSEvent){hover(nil);NSCursor.arrow.set()}
    override func mouseDown(with event:NSEvent){
        window?.makeFirstResponder(self)
        pendingInspect?.cancel()
        pressedID=hit(local(event))
        grabPoint=local(event);startOrigin=origin;didDrag=false
    }
    override func mouseDragged(with event:NSEvent){
        guard let start=grabPoint else{return}
        let p=local(event), dx=p.x-start.x,dy=p.y-start.y
        if !didDrag && abs(dx)+abs(dy)<3{return}
        if !didDrag {hover(nil);NSCursor.closedHand.set()}
        didDrag=true
        origin=CGPoint(x:startOrigin.x+dx,y:startOrigin.y+dy)
        needsDisplay=true
    }
    override func mouseUp(with event:NSEvent) {
        let p=local(event)
        defer{grabPoint=nil;pressedID=nil;didDrag=false}
        if didDrag { NSCursor.openHand.set();hover(hit(p));return }
        guard hit(p)==pressedID else{return}
        guard let id=pressedID,let b=layoutMap.boxes[id],let n=rows[id] else {
            lastCard=nil
            if event.clickCount==2 {center(initial:false)} else {onInspect?("")}
            return
        }
        let point=world(p)
        if zoom>=0.48 && point.x>b.maxX-40 && point.y>b.maxY-26 && (counts[id] ?? 0)>0 {
            lastCard=nil
            if event.clickCount==1 {onFold?(id)}
            return
        }
        if event.clickCount==2 && lastCard==id {
            lastCard=nil
            n.open()
            return
        }
        lastCard=id
        // The inspector can cover the next click in the rightmost column.
        // Respect the user's double-click interval only where that can happen.
        if selectedID == nil && p.x>bounds.width-340 {
            let work=DispatchWorkItem{[weak self] in
                guard let self,self.active,self.rows[id] != nil else{return}
                self.onInspect?(id)
            }
            pendingInspect=work
            DispatchQueue.main.asyncAfter(deadline:.now()+NSEvent.doubleClickInterval,execute:work)
        } else {
            onInspect?(id)
        }
    }
    override func scrollWheel(with event:NSEvent){
        guard active else {super.scrollWheel(with:event);return}
        let k:CGFloat=event.hasPreciseScrollingDeltas ? 1:16
        let dx=event.scrollingDeltaX*k, dy=event.scrollingDeltaY*k
        if event.modifierFlags.intersection([.command,.control]).isEmpty {
            origin.x+=dx;origin.y+=dy;needsDisplay=true
        } else {trackMagnification(event);adjust(zoom*exp(max(-0.75,min(0.75,dy/260))),at:local(event))}
        if pointerID != nil {hover(nil)}
    }
    override func magnify(with event:NSEvent){if active{trackMagnification(event);adjust(zoom*max(0.1,1+event.magnification),at:local(event))}}
    override func smartMagnify(with event:NSEvent){if zoom>1.2{center(initial:false)}else{adjust(1.85,at:local(event))}}
    override func keyDown(with event:NSEvent){
        guard active,!order.isEmpty else{super.keyDown(with:event);return}
        switch event.keyCode {
        case 123,124,125,126:
            let offset=event.keyCode==123 || event.keyCode==126 ? -1:1
            let current=focusedID.flatMap{order.firstIndex(of:$0)} ?? (offset<0 ? 0 : -1)
            let id=order[(current+offset+order.count)%order.count]
            pointerID=nil; focusedID=id; updateTrace()
            if let box=layoutMap.boxes[id],!bounds.contains(screen(box)){locate(id)}
        case 36,76: if let id=focusedID ?? pointerID{rows[id]?.open()}
        case 49: if let id=focusedID ?? pointerID{onInspect?(id)}
        case 53: focusedID=nil;updateTrace();onInspect?("")
        default:super.keyDown(with:event)
        }
    }
    override func menu(for event:NSEvent)->NSMenu?{
        let m=NSMenu()
        func add(_ title:String,_ action:Selector,_ id:String=""){
            let item=NSMenuItem(title:title,action:action,keyEquivalent:"");item.target=self;item.representedObject=id;m.addItem(item)
        }
        if let id=hit(local(event)){
            add(tr("Open in Codex", "在 Codex 中打开"),#selector(openItem(_:)),id)
            add(tr("Show details", "查看详情"),#selector(inspectItem(_:)),id)
            add(tr("Copy chat link", "复制对话链接"),#selector(copyItem(_:)),id)
            if (counts[id] ?? 0)>0 {add(folds.contains(id) ? tr("Expand subagents", "展开下级"):tr("Collapse subagents", "收起下级"),#selector(foldItem(_:)),id)}
            m.addItem(.separator())
        }
        add(tr("Fit all", "显示全部"),#selector(fitItem(_:)));add(tr("Actual size", "实际大小"),#selector(realItem(_:)))
        return m
    }
    @objc private func openItem(_ i:NSMenuItem){if let id=i.representedObject as? String{rows[id]?.open()}}
    @objc private func inspectItem(_ i:NSMenuItem){if let id=i.representedObject as? String{onInspect?(id)}}
    @objc private func foldItem(_ i:NSMenuItem){if let id=i.representedObject as? String{onFold?(id)}}
    @objc private func copyItem(_ i:NSMenuItem){
        if let id=i.representedObject as? String,UUID(uuidString:id) != nil{
            NSPasteboard.general.clearContents();NSPasteboard.general.setString("codex://threads/"+id,forType:.string)
        }
    }
    @objc private func realItem(_ i:NSMenuItem){adjust(1,at:mid)}
    @objc private func fitItem(_ i:NSMenuItem){center(initial:false)}
}
