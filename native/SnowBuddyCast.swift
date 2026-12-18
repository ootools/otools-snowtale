// Six desktop buddy kinds adapted from SnowTale Sources/SnowScene+Buddies.swift
// at 55524ebb2b6dee7c82551109753477957b56e139; MIT, see ../LICENSE.
// Pointer dragging, ladders, parachutes, wall climbing, gift opening and
// third-party window attachment are intentionally not ported into the
// wallpaper overlay; strolling, dodging and cannon targeting are local.
import AppKit
import SpriteKit

enum SnowBuddyKind: String, CaseIterable {
    case puppy, penguin, reindeer, gingerbread, polarBear, elf
}

@MainActor private func makeSnowBuddyNode(kind: SnowBuddyKind) -> (SKNode, SKNode, SKNode) {
        let root = SKNode()
        let scaler = SKNode()
        scaler.setScale(1.24)
        let body = SKNode()
        scaler.addChild(body)
        root.addChild(scaler)

        func shape(_ s: SKShapeNode, _ c: NSColor, _ p: CGPoint, z: CGFloat = 0) -> SKShapeNode {
            s.fillColor = c
            s.strokeColor = .clear
            s.position = p
            s.zPosition = z
            return s
        }

        let pawF = SKNode()
        let red = NSColor(calibratedRed: 0.88, green: 0.16, blue: 0.22, alpha: 1)
        let green = NSColor(calibratedRed: 0.16, green: 0.62, blue: 0.34, alpha: 1)
        let gold = NSColor(calibratedRed: 0.98, green: 0.80, blue: 0.26, alpha: 1)
        let dark = NSColor(calibratedWhite: 0.12, alpha: 1)
        let cheek = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.70, alpha: 0.74)

        switch kind {
        case .puppy:
            let fur = NSColor(calibratedWhite: 0.98, alpha: 1)
            let shade = NSColor(calibratedRed: 0.89, green: 0.92, blue: 0.97, alpha: 1)
            let earWarm = NSColor(calibratedRed: 0.93, green: 0.81, blue: 0.68, alpha: 1)

            let tail = SKNode()
            tail.position = CGPoint(x: -11, y: 12); tail.zPosition = -0.5
            let tailBall = shape(SKShapeNode(ellipseOf: CGSize(width: 9, height: 12)), shade, CGPoint(x: -2, y: 5))
            tailBall.zRotation = 0.45
            tail.addChild(tailBall); body.addChild(tail)
            tail.run(.repeatForever(.sequence([.rotate(toAngle: 0.28, duration: 0.18), .rotate(toAngle: -0.22, duration: 0.18)])))

            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 5)), shade, CGPoint(x: -6, y: 3), z: 0))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 5)), fur, CGPoint(x: 6, y: 3), z: 2))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 22, height: 17)), fur, CGPoint(x: -1, y: 10), z: 1))

            pawF.position = CGPoint(x: 7, y: 11); pawF.zPosition = 3
            pawF.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 5.5)), fur, CGPoint(x: 3, y: -2)))
            body.addChild(pawF)

            body.addChild(shape(SKShapeNode(rectOf: CGSize(width: 17, height: 5), cornerRadius: 2.5), red, CGPoint(x: 2, y: 17), z: 3.5))
            let scarfTail = shape(SKShapeNode(rectOf: CGSize(width: 4.5, height: 9), cornerRadius: 2), green, CGPoint(x: -4, y: 13), z: 3.6)
            scarfTail.zRotation = 0.22; body.addChild(scarfTail)

            let head = SKNode(); head.position = CGPoint(x: 3, y: 24); head.zPosition = 4; body.addChild(head)
            for sx in [-1.0, 1.0] as [CGFloat] {
                let ear = shape(SKShapeNode(ellipseOf: CGSize(width: 7.5, height: 11)), earWarm, CGPoint(x: sx * 10.5, y: 0), z: -0.2)
                ear.zRotation = sx * -0.24; head.addChild(ear)
            }
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 22, height: 19)), fur, .zero, z: 0))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.4), cheek, CGPoint(x: -3.5, y: -2.2), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.4), cheek, CGPoint(x: 8.5, y: -2.2), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.5), dark, CGPoint(x: 0.2, y: 1.5), z: 1.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.5), dark, CGPoint(x: 6.8, y: 1.5), z: 1.5))
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 3.4, height: 2.4)), dark, CGPoint(x: 4.0, y: -0.6), z: 1.5))

            let hatCone = CGMutablePath()
            hatCone.move(to: CGPoint(x: -7, y: 8))
            hatCone.addQuadCurve(to: CGPoint(x: -9, y: 20), control: CGPoint(x: -3, y: 19))
            hatCone.addQuadCurve(to: CGPoint(x: 7, y: 8), control: CGPoint(x: 3, y: 16))
            hatCone.closeSubpath()
            head.addChild(shape(SKShapeNode(path: hatCone), red, .zero, z: 2))
            head.addChild(shape(SKShapeNode(rectOf: CGSize(width: 17, height: 4.5), cornerRadius: 2.2), fur, CGPoint(x: 0, y: 8), z: 2.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 3.2), fur, CGPoint(x: -9.5, y: 20), z: 2.6))

        case .penguin:
            let navy = NSColor(calibratedRed: 0.14, green: 0.21, blue: 0.36, alpha: 1)
            let white = NSColor(calibratedWhite: 0.99, alpha: 1)
            let orange = NSColor(calibratedRed: 0.98, green: 0.58, blue: 0.14, alpha: 1)

            // 橘色小脚丫 + 胖墩藏青企鹅身 + 奶白肚皮
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 4)), orange, CGPoint(x: -4, y: 2), z: 0))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 4)), orange, CGPoint(x: 6, y: 2), z: 2))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 24, height: 26)), navy, CGPoint(x: 0, y: 15), z: 1))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 16, height: 18)), white, CGPoint(x: 2, y: 13), z: 1.5))

            // 扇动小翅膀
            pawF.position = CGPoint(x: 5, y: 15); pawF.zPosition = 3
            let wing = shape(SKShapeNode(ellipseOf: CGSize(width: 7, height: 13)), navy, CGPoint(x: 5, y: -2))
            wing.zRotation = -0.35
            pawF.addChild(wing)
            body.addChild(pawF)
            pawF.run(.repeatForever(.sequence([.rotate(toAngle: 0.22, duration: 0.28), .rotate(toAngle: -0.14, duration: 0.28)])))

            // 暖金红条纹围巾
            body.addChild(shape(SKShapeNode(rectOf: CGSize(width: 19, height: 4.5), cornerRadius: 2.2), red, CGPoint(x: 1, y: 22), z: 3.4))
            body.addChild(shape(SKShapeNode(rectOf: CGSize(width: 4.5, height: 8), cornerRadius: 1.8), gold, CGPoint(x: -4, y: 17), z: 3.5))

            // 头部 + 可爱尖嘴 + 圣诞红耳罩
            let head = SKNode(); head.position = CGPoint(x: 1, y: 29); head.zPosition = 4; body.addChild(head)
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 20, height: 18)), navy, .zero, z: 0))
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 15, height: 12)), white, CGPoint(x: 2.5, y: -1.5), z: 0.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.1), cheek, CGPoint(x: -1.5, y: -2.5), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.1), cheek, CGPoint(x: 7.5, y: -2.5), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.4), dark, CGPoint(x: 0.5, y: 1.0), z: 1.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.4), dark, CGPoint(x: 6.5, y: 1.0), z: 1.5))
            let beak = CGMutablePath()
            beak.move(to: CGPoint(x: 5, y: -0.8)); beak.addLine(to: CGPoint(x: 11.5, y: -2.2)); beak.addLine(to: CGPoint(x: 5, y: -3.8)); beak.closeSubpath()
            head.addChild(shape(SKShapeNode(path: beak), orange, .zero, z: 2))
            head.addChild(shape(SKShapeNode(circleOfRadius: 4.2), red, CGPoint(x: -9, y: 1), z: 2.2))

        case .reindeer:
            let caramel = NSColor(calibratedRed: 0.58, green: 0.34, blue: 0.18, alpha: 1)
            let cream = NSColor(calibratedRed: 0.93, green: 0.82, blue: 0.66, alpha: 1)
            let antler = NSColor(calibratedRed: 0.92, green: 0.78, blue: 0.42, alpha: 1)

            // 小圆尾巴 + 四只小蹄
            body.addChild(shape(SKShapeNode(circleOfRadius: 4.2), cream, CGPoint(x: -11, y: 13), z: -0.2))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 6, height: 6.5)), dark, CGPoint(x: -6, y: 3), z: 0))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 6, height: 6.5)), dark, CGPoint(x: 6, y: 3), z: 2))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 23, height: 17)), caramel, CGPoint(x: -1, y: 11), z: 1))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 13, height: 9)), cream, CGPoint(x: 1, y: 9), z: 1.3))

            pawF.position = CGPoint(x: 7, y: 10); pawF.zPosition = 3
            pawF.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 6.5, height: 5.5)), caramel, CGPoint(x: 3, y: -2)))
            body.addChild(pawF)

            // 绿项圈 + 金铃铛
            body.addChild(shape(SKShapeNode(rectOf: CGSize(width: 15, height: 4), cornerRadius: 2), green, CGPoint(x: 2, y: 18), z: 3.4))
            body.addChild(shape(SKShapeNode(circleOfRadius: 3.0), gold, CGPoint(x: 7, y: 15.5), z: 3.6))

            // 头部 + 小分叉金鹿角 + 发光红鼻子
            let head = SKNode(); head.position = CGPoint(x: 3, y: 25); head.zPosition = 4; body.addChild(head)
            for sx in [-1.0, 1.0] as [CGFloat] {
                let stem = shape(SKShapeNode(rectOf: CGSize(width: 2.8, height: 12), cornerRadius: 1.4), antler, CGPoint(x: sx * 5, y: 12), z: -0.2)
                stem.zRotation = sx * -0.25; head.addChild(stem)
                let br = shape(SKShapeNode(rectOf: CGSize(width: 2.2, height: 6), cornerRadius: 1.1), antler, CGPoint(x: sx * 7.5, y: 14), z: -0.2)
                br.zRotation = sx * -0.8; head.addChild(br)
            }
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 20, height: 18)), caramel, .zero, z: 0))
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 12, height: 9)), cream, CGPoint(x: 5, y: -3), z: 0.8))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.5), dark, CGPoint(x: 0.5, y: 2.0), z: 1.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.5), dark, CGPoint(x: 6.8, y: 2.0), z: 1.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 3.0), red, CGPoint(x: 9.5, y: -1.2), z: 2.2))

        case .gingerbread:
            let cookie = NSColor(calibratedRed: 0.72, green: 0.43, blue: 0.21, alpha: 1)
            let icing = NSColor(calibratedWhite: 0.99, alpha: 1)

            // 胖嘟嘟姜饼四肢 + 身体
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 7)), cookie, CGPoint(x: -5, y: 4), z: 0))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 7)), cookie, CGPoint(x: 5, y: 4), z: 2))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 21, height: 19)), cookie, CGPoint(x: 0, y: 12), z: 1))

            // 糖果纽扣 + 绿色小领结
            body.addChild(shape(SKShapeNode(circleOfRadius: 2.2), red, CGPoint(x: 2, y: 14), z: 2.2))
            body.addChild(shape(SKShapeNode(circleOfRadius: 2.2), green, CGPoint(x: 2, y: 8.5), z: 2.2))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 10, height: 5)), green, CGPoint(x: 2, y: 19), z: 3.3))
            body.addChild(shape(SKShapeNode(circleOfRadius: 2.0), red, CGPoint(x: 2, y: 19), z: 3.4))

            pawF.position = CGPoint(x: 8, y: 13); pawF.zPosition = 3
            pawF.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 5.5)), cookie, CGPoint(x: 3, y: 0)))
            pawF.addChild(shape(SKShapeNode(rectOf: CGSize(width: 2.2, height: 5), cornerRadius: 1), icing, CGPoint(x: 4.5, y: 0), z: 1))
            body.addChild(pawF)

            // 姜饼圆脑袋 + 白糖霜发顶
            let head = SKNode(); head.position = CGPoint(x: 1, y: 27); head.zPosition = 4; body.addChild(head)
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 20, height: 18)), cookie, .zero, z: 0))
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 14, height: 5)), icing, CGPoint(x: 0, y: 7.5), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.1), cheek, CGPoint(x: -2.5, y: -2), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.1), cheek, CGPoint(x: 7.5, y: -2), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.5), icing, CGPoint(x: 0, y: 1.5), z: 1.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.5), icing, CGPoint(x: 6, y: 1.5), z: 1.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 0.8), dark, CGPoint(x: 0.4, y: 1.5), z: 1.8))
            head.addChild(shape(SKShapeNode(circleOfRadius: 0.8), dark, CGPoint(x: 6.4, y: 1.5), z: 1.8))
            let smile = CGMutablePath()
            smile.move(to: CGPoint(x: 0, y: -3.2))
            smile.addQuadCurve(to: CGPoint(x: 6.5, y: -3.2), control: CGPoint(x: 3.2, y: -6.2))
            let sm = SKShapeNode(path: smile)
            sm.strokeColor = icing; sm.lineWidth = 1.6; sm.lineCap = .round; sm.zPosition = 1.8
            head.addChild(sm)

        case .polarBear:
            let fur = NSColor(calibratedRed: 0.98, green: 0.99, blue: 1.0, alpha: 1)
            let shade = NSColor(calibratedRed: 0.85, green: 0.91, blue: 0.97, alpha: 1)

            // 圆滚小尾巴 + 胖爪子 + 北极熊圆滚身材
            body.addChild(shape(SKShapeNode(circleOfRadius: 4.5), shade, CGPoint(x: -11, y: 12), z: -0.4))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 9, height: 6.5)), shade, CGPoint(x: -6, y: 3.5), z: 0))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 9, height: 6.5)), fur, CGPoint(x: 6, y: 3.5), z: 2))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 24, height: 19)), fur, CGPoint(x: 0, y: 11), z: 1))

            pawF.position = CGPoint(x: 8, y: 12); pawF.zPosition = 3
            pawF.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 6)), fur, CGPoint(x: 3, y: -1)))
            body.addChild(pawF)

            // 圣诞正红围巾 + 金色小挂饰
            body.addChild(shape(SKShapeNode(rectOf: CGSize(width: 19, height: 5), cornerRadius: 2.5), red, CGPoint(x: 1, y: 19), z: 3.4))
            let bScarf = shape(SKShapeNode(rectOf: CGSize(width: 4.5, height: 9), cornerRadius: 2), red, CGPoint(x: -4, y: 14), z: 3.5)
            bScarf.zRotation = 0.18; body.addChild(bScarf)

            // 熊头 + 圆耳朵 + 粉腮 + 绿金条纹冬日针织帽
            let head = SKNode(); head.position = CGPoint(x: 2, y: 26); head.zPosition = 4; body.addChild(head)
            for sx in [-1.0, 1.0] as [CGFloat] {
                head.addChild(shape(SKShapeNode(circleOfRadius: 4.2), fur, CGPoint(x: sx * 8.5, y: 7.5), z: -0.2))
                head.addChild(shape(SKShapeNode(circleOfRadius: 2.2), shade, CGPoint(x: sx * 8.5, y: 7.5), z: -0.1))
            }
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 22, height: 19)), fur, .zero, z: 0))
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 11, height: 8)), shade, CGPoint(x: 3.5, y: -2.2), z: 0.6))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.3), cheek, CGPoint(x: -3.2, y: -2.0), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.3), cheek, CGPoint(x: 8.5, y: -2.0), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.5), dark, CGPoint(x: 0.2, y: 1.6), z: 1.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.5), dark, CGPoint(x: 6.8, y: 1.6), z: 1.5))
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 3.8, height: 2.8)), dark, CGPoint(x: 4.2, y: -0.8), z: 1.6))

            let beanie = CGMutablePath()
            beanie.move(to: CGPoint(x: -7, y: 7))
            beanie.addQuadCurve(to: CGPoint(x: 7, y: 7), control: CGPoint(x: 0, y: 19))
            beanie.closeSubpath()
            head.addChild(shape(SKShapeNode(path: beanie), green, .zero, z: 2))
            head.addChild(shape(SKShapeNode(rectOf: CGSize(width: 15, height: 3.8), cornerRadius: 1.8), gold, CGPoint(x: 0, y: 7.2), z: 2.2))
            head.addChild(shape(SKShapeNode(circleOfRadius: 3.2), fur, CGPoint(x: 0, y: 15.5), z: 2.4))

        case .elf:
            let skin = NSColor(calibratedRed: 0.99, green: 0.85, blue: 0.74, alpha: 1)
            let boots = NSColor(calibratedRed: 0.36, green: 0.20, blue: 0.12, alpha: 1)

            // 翘头圣诞鞋 + 森林绿斗篷衣 + 金扣黑腰带
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8, height: 4.5)), boots, CGPoint(x: -4.5, y: 2.5), z: 0))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 8.5, height: 4.5)), boots, CGPoint(x: 5.5, y: 2.5), z: 2))
            let coat = CGMutablePath()
            coat.move(to: CGPoint(x: -10, y: 5))
            coat.addLine(to: CGPoint(x: -7, y: 20))
            coat.addLine(to: CGPoint(x: 7, y: 20))
            coat.addLine(to: CGPoint(x: 10, y: 5))
            coat.closeSubpath()
            body.addChild(shape(SKShapeNode(path: coat), green, .zero, z: 1))
            body.addChild(shape(SKShapeNode(rectOf: CGSize(width: 17, height: 3.2), cornerRadius: 1), dark, CGPoint(x: 0, y: 11), z: 1.5))
            body.addChild(shape(SKShapeNode(rectOf: CGSize(width: 4.5, height: 4.2), cornerRadius: 0.8), gold, CGPoint(x: 1.5, y: 11), z: 1.8))
            body.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 18, height: 6)), red, CGPoint(x: 0, y: 19), z: 2.2))

            // 戴红手套挥动的小手
            pawF.position = CGPoint(x: 7, y: 15); pawF.zPosition = 3
            pawF.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 7.5, height: 4.5)), green, CGPoint(x: 2, y: -1)))
            pawF.addChild(shape(SKShapeNode(circleOfRadius: 2.6), red, CGPoint(x: 5.5, y: -1), z: 0.5))
            body.addChild(pawF)

            // 尖耳朵萌脸 + 弯曲小精灵圣诞帽 + 金铃铛
            let head = SKNode(); head.position = CGPoint(x: 0.5, y: 27); head.zPosition = 4; body.addChild(head)
            for sx in [-1.0, 1.0] as [CGFloat] {
                let ear = CGMutablePath()
                ear.move(to: CGPoint(x: sx * 7, y: -1)); ear.addLine(to: CGPoint(x: sx * 13.5, y: 3)); ear.addLine(to: CGPoint(x: sx * 7, y: 3.5)); ear.closeSubpath()
                head.addChild(shape(SKShapeNode(path: ear), skin, .zero, z: -0.2))
            }
            head.addChild(shape(SKShapeNode(ellipseOf: CGSize(width: 18, height: 16.5)), skin, .zero, z: 0))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.0), cheek, CGPoint(x: -2.8, y: -2.0), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.0), cheek, CGPoint(x: 6.6, y: -2.0), z: 1))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.4), dark, CGPoint(x: -0.6, y: 1.2), z: 1.5))
            head.addChild(shape(SKShapeNode(circleOfRadius: 1.4), dark, CGPoint(x: 5.0, y: 1.2), z: 1.5))
            let elfSmile = CGMutablePath()
            elfSmile.move(to: CGPoint(x: 0, y: -2.8))
            elfSmile.addQuadCurve(to: CGPoint(x: 5.0, y: -2.8), control: CGPoint(x: 2.5, y: -5.2))
            let esm = SKShapeNode(path: elfSmile)
            esm.strokeColor = dark; esm.lineWidth = 1.3; esm.lineCap = .round; esm.zPosition = 1.6
            head.addChild(esm)

            let eHat = CGMutablePath()
            eHat.move(to: CGPoint(x: -8, y: 6))
            eHat.addQuadCurve(to: CGPoint(x: -10, y: 19), control: CGPoint(x: -2, y: 18))
            eHat.addQuadCurve(to: CGPoint(x: 8, y: 6), control: CGPoint(x: 4, y: 15))
            eHat.closeSubpath()
            head.addChild(shape(SKShapeNode(path: eHat), green, .zero, z: 2))
            head.addChild(shape(SKShapeNode(rectOf: CGSize(width: 17, height: 4), cornerRadius: 2), red, CGPoint(x: 0, y: 6.5), z: 2.4))
            head.addChild(shape(SKShapeNode(circleOfRadius: 2.7), gold, CGPoint(x: -10.5, y: 19), z: 2.6))
        }

        return (root, body, pawF)
    }


/// Local, bounds-checked buddy cast. Upstream allows 0...3 of each of the
/// six kinds and at most 14 total; this class keeps that exact configuration.
@MainActor
final class SnowBuddyCast {
    private struct Buddy {
        let kind: SnowBuddyKind
        let node: SKNode
        let paw: SKNode
        let prefersDock: Bool
        let baseY: CGFloat
        let minX: CGFloat
        let maxX: CGFloat
        let phase: TimeInterval
        var x: CGFloat
        var dir: CGFloat
        let speed: CGFloat
        var vy: CGFloat = 0
        var falling = false
    }

    let root = SKNode()
    private var buddies: [Buddy] = []
    private var counts = [1, 1, 1, 1, 1, 1]
    private var size: CGSize = .zero
    private var dockRect: CGRect = .zero
    private weak var dockPile: SnowPile?
    private var dockPileOriginX: CGFloat = 0
    private var enabled = true
    private(set) var spawned: UInt64 = 0
    private(set) var hits: UInt64 = 0
    private(set) var giftsCollected: UInt64 = 0

    init(size: CGSize) {
        root.zPosition = 8.5
        resize(size)
    }

    func resize(_ next: CGSize) {
        guard next.width > 1, next.height > 1, next != size else { return }
        size = next
        rebuild()
    }

    func setDockRect(_ rect: CGRect) {
        guard !rect.equalTo(dockRect) else { return }
        dockRect = rect
        rebuild()
    }

    func setDockPile(_ pile: SnowPile?, originX: CGFloat) {
        dockPile = pile
        dockPileOriginX = originX
    }

    struct CannonShooter {
        let index: Int
        let x: CGFloat
        let y: CGFloat
    }

    /// Upstream cannon easter egg is fired by whichever buddy triggers it,
    /// not by a fixed reindeer prop. Return an existing buddy for the cannon
    /// battery to stand beside.
    func cannonShooter() -> CannonShooter? {
        guard enabled, !root.isHidden, !buddies.isEmpty else { return nil }
        let index = Int.random(in: buddies.indices)
        let buddy = buddies[index]
        return CannonShooter(index: index,
                             x: buddy.node.position.x,
                             y: buddy.node.position.y)
    }

    func faceCannonShooter(_ index: Int, dir: CGFloat) {
        guard buddies.indices.contains(index) else { return }
        buddies[index].dir = dir
        buddies[index].node.xScale = dir < 0 ? -0.72 : 0.72
    }

    func animateCannonShooter(_ index: Int) {
        guard buddies.indices.contains(index) else { return }
        let paw = buddies[index].paw
        paw.removeAllActions()
        paw.run(.sequence([
            .rotate(toAngle: 0.85, duration: 0.16),
            .rotate(toAngle: -0.25, duration: 0.16),
            .rotate(toAngle: 0, duration: 0.14),
        ]))
    }

    private func surfaceY(for buddy: Buddy) -> CGFloat {
        guard buddy.prefersDock, let pile = dockPile,
              buddy.x >= dockPileOriginX,
              buddy.x <= dockPileOriginX + pile.width else { return buddy.baseY }
        return buddy.baseY + pile.surface(at: buddy.x - dockPileOriginX)
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        root.isHidden = !on
    }

    func apply(counts next: [Int]) {
        guard next.count == SnowBuddyKind.allCases.count else { return }
        let clamped = next.map { max(0, min(3, $0)) }
        guard clamped.reduce(0, +) <= 14 else { return }
        guard clamped != counts else { return }
        counts = clamped
        rebuild()
    }

    private func rebuild() {
        for buddy in buddies { buddy.node.removeAllActions(); buddy.node.removeFromParent() }
        buddies.removeAll()
        guard size.width > 100 else { return }
        let dockValid = dockRect.width > 100
        let dockWidth = dockValid ? dockRect.width : size.width * 0.52
        let dockLeft = dockValid ? dockRect.minX : size.width * 0.24
        let dockTop = dockValid ? min(max(0, dockRect.maxY), size.height) : 2
        let safeSpan = min(148, size.width * 0.14)
        let groundLeftMax = max(62, min(safeSpan, dockRect.minX - 24))
        let groundRightMin = min(size.width - 62, max(size.width - safeSpan, dockRect.maxX + 24))
        for (index, kind) in SnowBuddyKind.allCases.enumerated() {
            // Upstream dock cast is puppy/penguin/elf only. Reindeer belongs to
            // the ground team and must not skate across the Dock at dockTop.
            let prefersDock: Bool = kind == .puppy || kind == .penguin || kind == .elf
            let leftSide: Bool = kind == .puppy || kind == .reindeer
            for nth in 0..<counts[index] {
                let (node, _, paw) = makeSnowBuddyNode(kind: kind)
                let x: CGFloat
                let y: CGFloat
                let minX: CGFloat
                let maxX: CGFloat
                if prefersDock {
                    let base: CGFloat = kind == .puppy ? 0.20 : (kind == .elf ? 0.50 : 0.80)
                    let fraction = max(0.08, min(0.92, base + CGFloat(nth) * 0.09))
                    x = dockLeft + dockWidth * fraction
                    y = dockTop
                    minX = dockLeft + 18
                    maxX = max(minX + 20, dockLeft + dockWidth - 18)
                } else {
                    let offset = CGFloat(nth) * 30
                    if leftSide {
                        x = min(groundLeftMax - 12, 54 + offset)
                        minX = 28
                        maxX = max(minX + 20, groundLeftMax)
                    } else {
                        x = max(groundRightMin + 12, size.width - 54 - offset)
                        minX = min(groundRightMin, size.width - 48)
                        maxX = max(minX + 20, size.width - 28)
                    }
                    y = 2
                }
                node.position = CGPoint(x: x, y: y)
                node.setScale(0.72)
                node.xScale = leftSide ? 0.72 : -0.72
                root.addChild(node)
                buddies.append(Buddy(kind: kind, node: node, paw: paw,
                                     prefersDock: prefersDock, baseY: y,
                                     minX: minX, maxX: maxX,
                                     phase: Double(index) * 0.8 + Double(nth) * 0.5,
                                     x: x, dir: leftSide ? 1 : -1,
                                     speed: 34 + CGFloat(index * 3 + nth) * 2))
                spawned += 1
            }
        }
    }

    func update(_ dt: TimeInterval, time: CGFloat) {
        guard enabled, !root.isHidden else { return }
        let step = CGFloat(dt)
        for index in buddies.indices {
            var buddy = buddies[index]
            let surfaceY = self.surfaceY(for: buddy)
            if buddy.falling {
                var y = buddy.node.position.y + buddy.vy * step
                buddy.vy -= 720 * step
                if y <= surfaceY {
                    y = surfaceY
                    buddy.falling = false
                    buddy.vy = 0
                }
                buddy.node.position.y = y
            } else {
                buddy.x += buddy.dir * buddy.speed * step
                if buddy.x < buddy.minX || buddy.x > buddy.maxX {
                    buddy.x = min(max(buddy.minX, buddy.x), buddy.maxX)
                    buddy.dir *= -1
                }
                let landedY = self.surfaceY(for: buddy)
                buddy.node.position = CGPoint(x: buddy.x,
                                              y: landedY + sin(time * 3 + buddy.phase) * 1.2)
            }
            buddy.node.xScale = buddy.dir < 0 ? -0.72 : 0.72
            buddy.paw.zRotation = sin(time * 7 + buddy.phase) * 0.22
            buddies[index] = buddy
        }
    }

    func dodge(near x: CGFloat, surfaceY y: CGFloat, halfWidth: CGFloat = 62) -> Int {
        guard enabled, !root.isHidden else { return 0 }
        var count = 0
        for index in buddies.indices {
            let buddy = buddies[index]
            guard abs(y - surfaceY(for: buddy)) < 24,
                  abs(x - buddy.node.position.x) < halfWidth,
                  !buddy.falling else { continue }
            var jumping = buddy
            jumping.vy = 280
            jumping.falling = true
            jumping.node.removeAllActions()
            xBurst(in: root, at: CGPoint(x: buddy.node.position.x, y: buddy.baseY + 18),
                   count: 7, radius: 2, z: 11)
            buddies[index] = jumping
            count += 1
        }
        return count
    }

    /// A buddy within reach happily hops over and tucks a dropped gift away.
    func tryCollectGift(at point: CGPoint, radius: CGFloat = 38) -> Bool {
        guard enabled, !root.isHidden else { return false }
        var bestIndex: Int?
        var bestDistance = radius
        for (index, buddy) in buddies.enumerated() where !buddy.falling {
            let dx = abs(buddy.node.position.x - point.x)
            let dy = abs(buddy.node.position.y + 14 - point.y)
            guard dx <= bestDistance, dy <= 46 else { continue }
            bestDistance = dx
            bestIndex = index
        }
        guard let index = bestIndex else { return false }
        var buddy = buddies[index]
        buddy.dir = point.x >= buddy.node.position.x ? 1 : -1
        buddy.node.xScale = buddy.dir < 0 ? -0.72 : 0.72
        buddy.vy = 235
        buddy.falling = true
        buddy.paw.removeAllActions()
        buddy.paw.run(.sequence([
            .rotate(toAngle: 0.85, duration: 0.12),
            .rotate(toAngle: -0.2, duration: 0.14),
            .rotate(toAngle: 0, duration: 0.12),
        ]))
        buddies[index] = buddy
        giftsCollected += 1
        xBurst(in: root, at: point, count: 8, radius: 2.2, z: 12)
        return true
    }

    func targetPoints() -> [CGPoint] {
        buddies.map { CGPoint(x: $0.node.position.x, y: $0.node.position.y + 18) }
    }

    func hit(at point: CGPoint, radius: CGFloat = 24) -> Bool {
        for index in buddies.indices {
            let buddy = buddies[index]
            guard hypot(buddy.node.position.x - point.x,
                        buddy.node.position.y + 10 - point.y) <= radius else { continue }
            var reacting = buddy
            reacting.vy = 210
            reacting.falling = true
            // Animate the inner scaler so the root's ±0.72 facing xScale stays
            // intact; the squash/stretch reads as an unmistakable "bonk".
            let scaler = buddy.node.children.first
            let baseX = scaler?.xScale ?? 1
            let baseY = scaler?.yScale ?? 1
            scaler?.removeAllActions()
            let squash: SKAction = .scaleX(to: baseX * 1.16, y: baseY * 0.82, duration: 0.06)
            let stretch: SKAction = .scaleX(to: baseX * 0.93, y: baseY * 1.12, duration: 0.10)
            let settle: SKAction = .scaleX(to: baseX, y: baseY, duration: 0.12)
            scaler?.run(.sequence([squash, stretch, settle]))
            buddy.paw.zRotation += 0.35
            buddies[index] = reacting
            hits += 1
            xBurst(in: root, at: point, count: 11, radius: 2.4, z: 11)
            return true
        }
        return false
    }

    func snapshot() -> [String: Any] {
        ["enabled": enabled, "counts": counts, "buddies": buddies.count,
         "kinds": SnowBuddyKind.allCases.map(\.rawValue), "spawned": spawned,
         "hits": hits, "giftsCollected": giftsCollected,
         "positions": buddies.map { [$0.node.position.x, $0.node.position.y] }]
    }

    func remove() {
        for buddy in buddies { buddy.node.removeAllActions(); buddy.node.removeFromParent() }
        buddies.removeAll()
        root.removeAllChildren()
        root.removeFromParent()
    }
}

