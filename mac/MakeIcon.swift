import Cocoa
let image=NSImage(size:NSSize(width:1024,height:1024));image.lockFocus()
let tile=NSBezierPath(roundedRect:NSRect(x:64,y:64,width:896,height:896),xRadius:204,yRadius:204)
NSGradient(starting:NSColor(calibratedWhite:0.09,alpha:1),ending:NSColor(calibratedWhite:0.02,alpha:1))!.draw(in:tile,angle:-90)
let heights:[CGFloat]=[120,250,400,530,350,190,290]
for (i,h) in heights.enumerated(){NSColor(calibratedRed:0.97,green:0.61-Double(i)*0.025,blue:0.37,alpha:1).setFill();NSBezierPath(roundedRect:NSRect(x:238+CGFloat(i)*80,y:512-h/2,width:46,height:h),xRadius:23,yRadius:23).fill()}
image.unlockFocus();let rep=NSBitmapImageRep(data:image.tiffRepresentation!)!;try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
