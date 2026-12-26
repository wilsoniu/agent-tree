import AppKit

// All drawing uses screen points. Never resample a smaller card when zooming in.
struct CardStyle {
    let ink:CanvasInk
    let z,scale:CGFloat
    let name,role,task,small,number,state:NSFont
    private let truncation:NSParagraphStyle
    init(ink:CanvasInk, zoom:CGFloat, backingScale:CGFloat) {
        self.ink=ink; z=zoom; scale=backingScale
        func size(_ v:CGFloat)->CGFloat{max(4, (v * zoom * backingScale * 2).rounded() / (backingScale * 2))}
        name = .systemFont(ofSize:size(12.8),weight:.semibold)
        role = .monospacedSystemFont(ofSize:size(10.5),weight:.regular)
        task = .systemFont(ofSize:size(11.9),weight:.regular)
        small = .monospacedDigitSystemFont(ofSize:size(10.4),weight:.medium)
        number = .monospacedDigitSystemFont(ofSize:size(10.9),weight:.medium)
        state = .systemFont(ofSize:size(10.5),weight:.medium)
        let p=NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        p.alignment = .left
        p.allowsDefaultTighteningForTruncation=false
        truncation=p
    }
    private func snap(_ v:CGFloat)->CGFloat{(v*scale).rounded()/scale}
    func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat)->CGRect {
        CGRect(x:snap(x*z),y:snap(y*z),width:max(0,snap((x+w)*z)-snap(x*z)),height:max(0,snap((y+h)*z)-snap(y*z)))
    }
    private func fill(_ c:CGContext,_ frame:CGRect,_ color:NSColor,_ radius:CGFloat) {
        c.setFillColor(color.cgColor)
        let r=min(frame.height/2,min(frame.width/2,radius*z))
        c.addPath(CGPath(roundedRect:frame,cornerWidth:r,cornerHeight:r,transform:nil)); c.fillPath()
    }
    @discardableResult
    private func label(_ s:String,_ f:NSFont,_ color:NSColor,_ x:CGFloat,_ middle:CGFloat,_ maxW:CGFloat,measure:Bool=false)->CGFloat{
        guard maxW>4 && !s.isEmpty else{return 0}
        let a:[NSAttributedString.Key:Any]=[.foregroundColor:color,.font:f,.paragraphStyle:truncation]
        let one=s as NSString
        let height=ceil((f.ascender-f.descender+f.leading)*scale)/scale
        let r=CGRect(x:snap(x*z),y:snap(middle*z-height/2),width:snap(maxW*z),height:height+max(1,0.5*z))
        one.draw(with:r,options:[.usesLineFragmentOrigin,.truncatesLastVisibleLine],attributes:a)
        return measure ? min(maxW,ceil(one.size(withAttributes:a).width/z)) : maxW
    }
    private func stroke(_ c:CGContext,_ points:[(CGFloat,CGFloat)],_ color:NSColor,_ line:CGFloat=1.15){
        c.beginPath()
        for (i,p) in points.enumerated(){
            let q=CGPoint(x:p.0*z,y:p.1*z)
            if i==0{c.move(to:q)}else{c.addLine(to:q)}
        }
        c.setStrokeColor(color.cgColor);c.setLineWidth(max(1/scale,line*z));c.setLineCap(.round);c.setLineJoin(.round);c.strokePath()
    }
    private func statusGlyph(_ c:CGContext,_ status:String,_ x:CGFloat,_ y:CGFloat,_ color:NSColor){
        let disk=rect(x-4.6,y-4.6,9.2,9.2)
        c.setFillColor(color.cgColor)
        switch status{
        case "inProgress":
            c.setStrokeColor(color.cgColor);c.setLineWidth(max(1/scale,z));c.strokeEllipse(in:disk)
            c.fillEllipse(in:rect(x-2.4,y-2.4,4.8,4.8))
        case "completed":
            c.fillEllipse(in:disk)
            stroke(c,[(x-2.3,y),(x-0.6,y+1.7),(x+2.45,y-1.65)],ink.card,1.25)
        case "failed":
            c.fillEllipse(in:disk)
            stroke(c,[(x-1.7,y-1.7),(x+1.7,y+1.7)],ink.card)
            stroke(c,[(x+1.7,y-1.7),(x-1.7,y+1.7)],ink.card)
        default:
            c.fillEllipse(in:disk)
            stroke(c,[(x-1.3,y-1.8),(x-1.3,y+1.8)],ink.card)
            stroke(c,[(x+1.3,y-1.8),(x+1.3,y+1.8)],ink.card)
        }
    }
    func clock(_ n:Agent,at t:Date){
        label(n.duration(t),number,ink.muted,9,55,53)
    }
    func paint(_ n:Agent, in c:CGContext,width w:CGFloat,count:Int,folded:Bool) {
        let root=n.parentId==nil,live=n.status=="inProgress"
        let tint=AgentColor.tone(n.status,dark:ink.dark)
        let box=rect(0,0,w,StableLayout.cardHeight)
        let line=max(1/scale,snap(zoomLine(root)))
        let inner=box.insetBy(dx:line/2,dy:line/2)
        let shape=CGPath(roundedRect:inner,cornerWidth:7.5*z,cornerHeight:7.5*z,transform:nil)
        c.setFillColor(ink.card.cgColor)
        let border=root ? ink.trace : live ? tint.withAlphaComponent(0.72) : ink.border
        c.setStrokeColor(border.cgColor);c.setLineWidth(line);c.addPath(shape);c.drawPath(using:.fillStroke)
        if z<0.48 {
            fill(c,rect(0,0,5,StableLayout.cardHeight),tint,2)
            AgentAvatar.draw(id:n.id,root:root,in:rect(10,11,46,46),dark:ink.dark,scale:scale)
            let f=NSFont.systemFont(ofSize:26*z,weight:.semibold)
            label(n.title,f,ink.primary,64,33,w-74)
            return
        }
        // Measure in device points. A badge must also fit the longest translated
        // state at intermediate zoom levels, where fonts land on half pixels.
        let stateText = n.state
        let stateWidth = (stateText as NSString).size(withAttributes: [.font: state]).width
        let statusWidth = ceil((stateWidth + 1 / scale) / z) + 22
        let badgeX=w-26-statusWidth
        let av=rect(7,4,22,22)
        AgentAvatar.draw(id:n.id,root:root,in:av,dark:ink.dark,scale:scale)
        let avail=badgeX-38
        let used=label(n.title,name,ink.primary,34,14.7,avail,measure:true)
        if !n.role.isEmpty,n.role != n.title,avail-used>26 {
            label(n.role,role,ink.muted,40+used,15.5,avail-used-7)
        }
        fill(c,rect(badgeX,6.3,statusWidth,17.4),tint.withAlphaComponent(ink.dark ? 0.14:0.095),5)
        statusGlyph(c,n.status,badgeX+9.5,15,tint)
        label(stateText,state,tint,badgeX+17,14.8,statusWidth-17)
        let ix=w-13.2
        c.setLineWidth(max(1/scale,1.05*z));c.setStrokeColor(ink.muted.cgColor)
        c.strokeEllipse(in:rect(ix-5.8,9.2,11.6,11.6))
        stroke(c,[(ix,14.8),(ix,17.8)],ink.muted,1.25)
        c.setFillColor(ink.muted.cgColor);c.fillEllipse(in:rect(ix-0.8,11.7,1.6,1.6))
        let work=(n.activity.isEmpty ? n.task:n.activity)
        let lineText=work.isEmpty ? n.role : work.replacingOccurrences(of:"\n",with:" ")
        label(lineText,task,ink.secondary,9,35,w-18)
        let end=w-(count>0 ? 42:8)
        if !live { clock(n,at:.now) }
        let long=n.duration(.now).count>5
        let tokenX:CGFloat=long ? 63:49
        let ctx=n.context.flatMap{v in n.window.flatMap{$0>0 ? Double(v)/Double($0):nil}}
        let compact=(end-tokenX)<148
        let tok=amount(n.total)+(compact ? " T":" tok")
        var x=tokenX+label(tok,number,ink.muted,tokenX,55,end-tokenX,measure:true)+8
        if let rate=n.rate,rate.isFinite {
            let speed=(rate>=100 ? String(format:"%.0f",rate):String(format:"%.1f",rate))+"/s"
            x+=label(speed,small,live ? tint:ink.muted,x,55,end-x-(ctx == nil ? 0:31),measure:true)+7
        }
        if let f=ctx,end-x>=23 {
            let color=f>0.9 ? AgentColor.tone("failed",dark:ink.dark) : f>0.75 ? AgentColor.tone("interrupted",dark:ink.dark) : ink.muted
            let width:CGFloat=(f>=0.995 ? 30:24)
            let textX=end-width
            if textX-x>12 {
                let bar=min(25,textX-x-5)
                fill(c,rect(textX-bar-5,53.6,bar,3.8),ink.border,2)
                fill(c,rect(textX-bar-5,53.6,max(1,min(bar,bar*CGFloat(f))),3.8),f>0.75 ? color:tint,2)
            }
            label(String(format:"%.0f%%",f*100),small,color,textX,55,width+2)
        }
        if count>0{
            let x=w-36
            fill(c,rect(x,46.5,30,17),folded ? ink.trace.withAlphaComponent(0.18):ink.muted.withAlphaComponent(0.10),5)
            let tone=folded ? ink.trace:ink.secondary
            if folded{stroke(c,[(x+6,52),(x+9,55),(x+6,58)],tone)}
            else{stroke(c,[(x+4,54),(x+7,57),(x+10,54)],tone)}
            label(String(count),small,tone,x+13,55,16)
        }
    }
    private func zoomLine(_ root:Bool)->CGFloat { (root ? 1.45:1) * z }
}
