import VikunjaCore

enum TrashMapper {
    static func toDomain(_ dto: TrashedTaskDTO) -> TrashedTask {
        TrashedTask(
            task: TaskMapper.toDomain(dto.task),
            deletedAt: dto.deletion.deletedAt,
            deletedBy: dto.deletion.deletedBy.map(UserMapper.toDomain),
        )
    }

    static func toDomain(_ dto: TrashedProjectDTO) -> TrashedProject {
        TrashedProject(
            project: ProjectMapper.toDomain(dto.project),
            subprojects: (dto.subprojects ?? []).map {
                TrashedProject.Subproject(
                    id: .remote($0.id), title: $0.title, parentID: .remote($0.parentProjectId),
                )
            },
            deletedAt: dto.deletion.deletedAt,
            deletedBy: dto.deletion.deletedBy.map(UserMapper.toDomain),
        )
    }
}
