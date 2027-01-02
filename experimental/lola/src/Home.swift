import AppKit

final class ModeButton:NSButton {
    private let choice:Workspace
    private var tracking:NSTrackingArea?
    private var hover=false
    init(_ space:Workspace,_ y:Int,_ owner:AnyObject,_ action:Selector){
        choice=space
        super.init(frame:NSRect(x:24,y:y,width:542,height:72))
        title=space.label;tag=space.rawValue;target=owner;self.action=action
        isBordered=false;setButtonType(.momentaryChange)
        setAccessibilityLabel(space.label+". "+space.description)
    }
    required init?(coder:NSCoder){nil}
    override func updateTrackingAreas(){
        if let tracking{removeTrackingArea(tracking)}
        let next=NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self,userInfo:nil)
        tracking=next;addTrackingArea(next);super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent){hover=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){hover=false;needsDisplay=true}
    override func draw(_ dirtyRect:NSRect){
        let color:[NSColor]=[.secondaryLabelColor,.systemTeal,.systemIndigo,.systemOrange,.systemBlue]
        let tint=color[tag]
        let path=NSBezierPath(roundedRect:bounds.insetBy(dx:1,dy:1),xRadius:14,yRadius:14)
        (hover || isHighlighted ? tint.withAlphaComponent(isHighlighted ? 0.21:0.09):NSColor.controlBackgroundColor).setFill()
        path.fill()
        (hover ? tint:NSColor.separatorColor).setStroke();path.stroke()
        tint.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect:NSRect(x:15,y:14,width:44,height:44),xRadius:12,yRadius:12).fill()
        let config=NSImage.SymbolConfiguration(pointSize:20,weight:.medium).applying(.init(paletteColors:[tint]))
        if let image=NSImage(systemSymbolName:choice.symbol,accessibilityDescription:nil)?.withSymbolConfiguration(config){
            image.draw(in:NSRect(x:37-image.size.width/2,y:36-image.size.height/2,width:image.size.width,height:image.size.height),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        }
        func drawText(_ text:String,_ x:CGFloat,_ top:CGFloat,_ font:NSFont,_ color:NSColor){
            let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:color]
            (text as NSString).draw(at:NSPoint(x:x,y:isFlipped ? top:72-top-(text as NSString).size(withAttributes:attrs).height),withAttributes:attrs)
        }
        drawText(choice.label,74,14,.systemFont(ofSize:16,weight:.semibold),.labelColor)
        drawText(choice.description,74,38,.systemFont(ofSize:13),.secondaryLabelColor)
        drawText("⌘\(tag)",495,26,.monospacedSystemFont(ofSize:13,weight:.medium),.secondaryLabelColor)
    }
}
