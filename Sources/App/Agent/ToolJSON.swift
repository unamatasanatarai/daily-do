import Foundation

/// The JSON shapes tools return. Absent values are left out rather than sent as null.
enum ToolJSON {
    static func task(_ task: TaskItem, full: Bool) -> [String: Any] {
        var json: [String: Any?] = [
            "id": TaskID.format(task.id),
            "title": task.title,
            "description": task.description,
            "completed": task.completed,
            "priority": task.priority.name,
            "project": task.project,
            "start_date": task.startDate,
            "due_date": task.dueDate,
            "estimate_hours": task.estimateHours,
            "fields": task.fields,
            "blocks": task.blocks.map(TaskID.format),
            "blocked_by": task.blockedBy.map(TaskID.format),
            "is_blocked": task.isBlocked,
            "comment_count": task.comments.count,
            "created_at": task.createdAt,
            "updated_at": task.updatedAt,
            "completed_at": task.completedAt
        ]
        if full {
            json["comments"] = task.comments.map(comment)
        }
        return json.compactMapValues { $0 }
    }

    static func comment(_ comment: TaskComment) -> [String: Any] {
        let json: [String: Any?] = ["id": comment.id, "author": comment.author, "body": comment.body,
                                    "created_at": comment.createdAt, "edited_at": comment.editedAt]
        return json.compactMapValues { $0 }
    }

    static func activity(_ entry: ActivityEntry) -> [String: Any] {
        ["author": entry.author, "summary": entry.summary, "created_at": entry.createdAt]
    }

    static func field(_ field: CustomField) -> [String: Any] {
        let json: [String: Any?] = [
            "name": field.name,
            "type": field.type.rawValue,
            "options": field.type == .select ? field.options.map { ["name": $0, "color": field.color(of: $0)] } : nil,
            "default": field.defaultValue,
            "prefix": nonEmpty(field.prefix),
            "suffix": nonEmpty(field.suffix),
            "projects": field.projects
        ]
        return json.compactMapValues { $0 }
    }

    static func project(_ project: ProjectSummary) -> [String: Any] {
        ["name": project.name, "open_tasks": project.openTasks, "total_tasks": project.totalTasks, "color": project.color]
    }

    static func settings(_ settings: WorkSettings) -> [String: Any] {
        ["capacity_hours": settings.capacityHours,
         "working_days": settings.workingDays.sorted().map { WorkSettings.weekdayNames[($0 - 1) % 7] },
         "days_off": settings.daysOff.sorted()]
    }

    static func workload(_ days: [WorkloadDay]) -> [String: Any] {
        [
            "from": days.first?.date ?? "",
            "to": days.last?.date ?? "",
            "total_hours": rounded(days.reduce(0) { $0 + $1.hours }),
            "days": days.map(workloadDay)
        ]
    }

    static func workloadDay(_ day: WorkloadDay) -> [String: Any] {
        [
            "date": day.date,
            "hours": rounded(day.hours),
            "capacity": rounded(day.capacity),
            "available": rounded(day.available),
            "projects": day.byProject.map { ["project": $0.project, "hours": rounded($0.hours)] },
            "tasks": day.entries.map { ["id": TaskID.format($0.task.id), "title": $0.task.title, "hours": rounded($0.hours)] }
        ]
    }

    static func rounded(_ hours: Double) -> Double {
        (hours * 100).rounded() / 100
    }

    static func encode(_ value: Any, pretty: Bool = false) -> String {
        let options: JSONSerialization.WritingOptions = pretty
            ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
            : [.sortedKeys, .withoutEscapingSlashes]
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: options) else {
            return "null"
        }
        return String(decoding: data, as: UTF8.self)
    }
}
