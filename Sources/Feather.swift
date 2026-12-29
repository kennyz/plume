import AppKit

enum Feather {
    static let image: NSImage = {
        let img = NSImage(size:NSSize(width:32,height:32),flipped:true) { _ in
            let p = NSBezierPath()
            p.move(to:.init(x:4,y:26))
            p.curve(to:.init(x:17,y:5),controlPoint1:.init(x:5,y:16),controlPoint2:.init(x:9,y:9))
            p.line(to:.init(x:15,y:9))
            p.curve(to:.init(x:30,y:2),controlPoint1:.init(x:19,y:5),controlPoint2:.init(x:24,y:3))
            p.curve(to:.init(x:23,y:17),controlPoint1:.init(x:29,y:8),controlPoint2:.init(x:27,y:14))
            for (x,y) in [(17,18),(21,19),(15,23),(7,25)] { p.line(to:.init(x:x,y:y)) }
            p.curve(to:.init(x:23,y:9),controlPoint1:.init(x:11,y:18),controlPoint2:.init(x:16,y:13))
            p.curve(to:.init(x:3,y:30),controlPoint1:.init(x:12,y:15),controlPoint2:.init(x:7,y:22))
            p.line(to:.init(x:1,y:30))
            p.close()
            NSColor.black.setFill(); p.fill()
            return true
        }
        img.isTemplate = true
        return img
    }()
}
