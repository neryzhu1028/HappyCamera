import Foundation

@main struct PoseChecks {
    static func main() throws {
        let url = URL(fileURLWithPath: "Qushi/Resources/Poses.json")
        let poses = try JSONDecoder().decode([PoseTemplate].self, from: Data(contentsOf: url))
        precondition(Set(poses.map(\.id)).count == poses.count, "Template IDs must be unique")
        let captureAspects = [CGFloat(4.0 / 3.0), 16.0 / 9.0, 3.0 / 4.0, 9.0 / 16.0, 1, 0.46, 2.17]
        for pose in poses {
            precondition(pose.aspect > 0)
            if pose.referenceOnly == true {
                precondition(!pose.canGuide && pose.people.isEmpty)
            } else {
                precondition(pose.canGuide)
            }
            if let image = pose.image, let outline = pose.mask {
                for file in [image, outline] {
                    precondition(FileManager.default.fileExists(atPath: "Qushi/Resources/" + file))
                }
            }
            for person in pose.people {
                precondition(person.joints.values.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
                for (name, point) in person.mirrored().mirrored().joints {
                    let reference = person.joints[name]!
                    precondition(abs(point.x - reference.x) < 1e-9 && point.y == reference.y)
                }
            }
            for aspect in captureAspects {
                for guide in FramingGuide.allCases {
                    let composition = PoseComposition(template: pose, aspect: aspect, guide: guide)
                    let image = composition.imageFrame
                    let subject = composition.subjectFrame
                    let margin: CGFloat = 0.000001
                    precondition(abs(image.width * aspect / image.height - pose.aspect) < margin,
                                 "Reference proportions changed for \(pose.id)")
                    precondition(PoseComposition.unitFrame.insetBy(dx: -margin, dy: -margin).contains(subject),
                                 "Reference subject clipped for \(pose.id)")
                    let originalFit = max(1, aspect / pose.aspect)
                    precondition(composition.crop.width >= originalFit * 0.92 - margin)
                    precondition(subject.width <= 0.87 + margin && subject.height <= 0.84 + margin)
                    precondition(subject.minX >= 0.055 - margin && subject.minY >= 0.055 - margin)
                    precondition(subject.maxX <= 0.945 + margin && subject.maxY <= 0.945 + margin)
                    for person in pose.people {
                        let aligned = composition.project(person, mirrored: false)
                        let mirror = composition.project(person, mirrored: true).mirrored()
                        for (joint, point) in person.joints {
                            guard let mapped = aligned.joints[joint], let mirrored = mirror.joints[joint] else {
                                preconditionFailure("Missing projected joint for \(pose.id)")
                            }
                            precondition(abs(mapped.x - (image.minX + point.x * image.width)) < margin)
                            precondition(abs(mapped.y - (image.minY + point.y * image.height)) < margin)
                            precondition(abs(mirrored.x - mapped.x) < margin && mirrored.y == mapped.y)
                        }
                    }
                }
            }
            precondition(PoseMatcher.evaluate(targets: pose.people, actual: pose.people, mode: .precision).ready == pose.canGuide)
            precondition(!PoseMatcher.evaluate(targets: pose.people, actual: [], mode: .precision).ready)
            if pose.people.count > 1 {
                let missing = Array(pose.people.dropLast())
                precondition(!PoseMatcher.evaluate(targets: pose.people, actual: missing, mode: .precision).ready)
                precondition(!PoseMatcher.evaluate(targets: pose.people, actual: missing, mode: .relaxed).ready)
            }
        }
        for id in ["maternity-01", "maternity-04", "maternity-06"] {
            let template = poses.first { $0.id == id }!
            let crops = captureAspects.prefix(4).map { PoseComposition(template: template, aspect: $0).crop }
            precondition(crops[0] != crops[1] && crops[2] != crops[3])
        }
        precondition(poses.contains { template in
            let golden = PoseComposition(template: template, aspect: 0.75, guide: .golden)
            let thirds = PoseComposition(template: template, aspect: 0.75, guide: .thirds)
            return golden.crop.origin != thirds.crop.origin
        })
        guard let group = poses.first(where: { $0.people.count == 3 }) else {
            fatalError("Expected a group sample")
        }
        var slightlyDifferent = group.people
        var joints = slightlyDifferent[2].joints
        if let wrist = joints["leftWrist"] {
            joints["leftWrist"] = PosePoint(x: wrist.x, y: max(0.05, wrist.y - 0.23))
            slightlyDifferent[2] = PersonPose(joints: joints)
        }
        precondition(PoseMatcher.evaluate(targets: group.people, actual: slightlyDifferent, mode: .relaxed).ready)
        if let first = poses.first, var single = first.people.first?.joints, single.removeValue(forKey: "leftWrist") != nil {
            let blocked = PoseMatcher.evaluate(targets: first.people, actual: [PersonPose(joints: single)], mode: .precision)
            precondition(!blocked.ready && blocked.message.contains("遮挡"))
        }
        precondition(poses.contains { $0.matches(["雪地", "全身"]) })
        precondition(!poses.contains { $0.matches(["雪地", "四人横排在火星"]) })

        let largest = poses.filter { $0.canGuide }.max { $0.people.count < $1.people.count }!
        precondition(largest.people.count >= 6)
        precondition(PoseMatcher.evaluate(targets: largest.people, actual: Array(largest.people.reversed()), mode: .precision).ready)
        let bystander = PersonPose(joints: largest.people.first!.joints.mapValues {
            PosePoint(x: 0.96, y: $0.y * 0.4)
        })
        precondition(PoseMatcher.evaluate(targets: largest.people, actual: largest.people + [bystander], mode: .precision).ready)
        precondition(!PoseMatcher.evaluate(targets: largest.people, actual: Array(largest.people.dropLast()) + [bystander], mode: .precision).ready)
        let single = poses.first!.people.first!
        let shifted = PersonPose(joints: single.joints.mapValues { PosePoint(x: $0.x + 0.18, y: $0.y) })
        let shiftedResult = PoseMatcher.evaluate(targets: [single], actual: [shifted], mode: .precision)
        precondition(!shiftedResult.ready && shiftedResult.message.contains("左"))
        let small = PersonPose(joints: single.joints.mapValues {
            PosePoint(x: ($0.x - single.center!.x) * 0.6 + single.center!.x,
                      y: ($0.y - single.center!.y) * 0.6 + single.center!.y)
        })
        let smaller = PoseMatcher.evaluate(targets: [single], actual: [small], mode: .precision)
        precondition(!smaller.ready && smaller.message.contains("走近"))

        var gate = AutoShutterGate()
        let ready = PoseMatcher.Result(message: "", ready: true, score: 0.85)
        let notReady = PoseMatcher.Result(message: "", ready: false, score: 0.25)
        for tick in 0..<3 { precondition(!gate.observe(ready, mode: .precision, at: Double(tick))) }
        precondition(!gate.observe(notReady, mode: .precision, at: 3))
        for tick in 4..<7 { precondition(!gate.observe(ready, mode: .precision, at: Double(tick))) }
        precondition(gate.observe(ready, mode: .precision, at: 7))
        gate.reset()
        precondition(!gate.observe(ready, mode: .relaxed, at: 0))
        precondition(!gate.observe(ready, mode: .relaxed, at: 0.14))
        precondition(gate.observe(ready, mode: .relaxed, at: 0.28))
        gate.reset()
        precondition(!gate.observe(ready, mode: .candid, at: 0))
        precondition(gate.observe(ready, mode: .candid, at: 0.14))

        // Verify PoseAdjustment aligns visual frame and Vision projection in both mirrored and normal modes.
        let samplePose = poses.first!
        let sampleComp = PoseComposition(template: samplePose, aspect: 0.75, guide: .thirds)
        let adjustment = PoseAdjustment(scale: 1.25, offsetX: 0.08, offsetY: -0.05)
        for mirrored in [false, true] {
            let rect = sampleComp.adjustedImageFrame(mirrored: mirrored, adjustment: adjustment)
            let projected = sampleComp.project(samplePose.people[0], mirrored: mirrored, adjustment: adjustment)
            let mirroredPose = mirrored ? samplePose.people[0].mirrored() : samplePose.people[0]
            for (joint, rawPoint) in mirroredPose.joints {
                let expectedX = rect.minX + rawPoint.x * rect.width
                let expectedY = rect.minY + rawPoint.y * rect.height
                let actualPoint = projected.joints[joint]!
                precondition(abs(actualPoint.x - expectedX) < 1e-6 && abs(actualPoint.y - expectedY) < 1e-6,
                             "Adjusted projection mismatch for \(joint)")
            }
        }

        // Verify GuidanceStabilizer debounces transient hint flicker and promotes aligned immediately.
        var stabilizer = GuidanceStabilizer(holdDuration: 0.30)
        let s1 = stabilizer.observe(PoseMatcher.Result(message: "走近一点", ready: false, score: 0.45), at: 1.0)
        precondition(s1.message == "走近一点" && s1.direction == .closer && s1.level == .adjusting)
        let s2 = stabilizer.observe(PoseMatcher.Result(message: "向画面左侧移动", ready: false, score: 0.50), at: 1.15)
        precondition(s2.message == "走近一点", "Transient message should be debounced")
        let s3 = stabilizer.observe(PoseMatcher.Result(message: "向画面左侧移动", ready: false, score: 0.52), at: 1.50)
        precondition(s3.message == "向画面左侧移动" && s3.direction == .moveLeft)
        let s4 = stabilizer.observe(PoseMatcher.Result(message: "姿势已对齐", ready: true, score: 0.90), at: 1.55)
        precondition(s4.message == "姿势已对齐" && s4.level == .aligned && s4.direction == .aligned)

        print("姿势检查通过。\(poses.count) 组资源，\(poses.filter { $0.canGuide }.count) 组智能参考，覆盖关键词、镜像、手势变换、智能提醒防抖、缺人和关节遮挡，以及三种快门触发规则。")
    }
}
