import Foundation

/// Replays landmarks already measured on a target iPhone. It does not run Vision again.
@main struct ReplayPoseEvidence {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            print("用法 ReplayPoseEvidence 真机关键点.json")
            exit(1)
        }
        let catalog = try JSONDecoder().decode([PoseTemplate].self,
                                                from: Data(contentsOf: URL(fileURLWithPath: "Qushi/Resources/Poses.json")))
        let observations = try JSONDecoder().decode([String: [PersonPose]].self,
                                                    from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        var passed = 0
        var missingEvidence = 0
        var failed = 0
        for template in catalog where template.canGuide {
            guard let bodies = observations[template.id] else {
                print(template.id, "未记录真机关键点")
                missingEvidence += 1
                continue
            }
            let result = PoseMatcher.evaluate(targets: template.people, actual: bodies, mode: .precision)
            var remaining = bodies
            if let subject = template.people.last?.center,
               let index = remaining.indices.min(by: { lhs, rhs in
                   func distance(_ person: PersonPose) -> CGFloat {
                       guard let center = person.center else { return .greatestFiniteMagnitude }
                       return hypot(center.x - subject.x, center.y - subject.y)
                   }
                   return distance(remaining[lhs]) < distance(remaining[rhs])
               }) {
                remaining.remove(at: index)
            }
            let absent = PoseMatcher.evaluate(targets: template.people, actual: remaining, mode: .precision)
            if bodies.count >= template.people.count && result.ready && !absent.ready {
                passed += 1
            } else {
                failed += 1
                print(template.id, template.title, "未通过", Int(result.score * 100), "缺人结果", absent.ready)
            }
        }
        print("真机已有关键点重放：通过 \(passed)，失败 \(failed)，缺证据 \(missingEvidence)")
        if failed + missingEvidence > 0 { exit(1) }
    }
}
