import Shared
@testable import Backend

actor RouteUserRecorder {
    private(set) var user: UserRole?

    func set(_ user: UserRole?) {
        self.user = user
    }
}

struct RouteRouterSpy: Router {
    let recorder: RouteUserRecorder

    init(recorder: RouteUserRecorder) {
        self.recorder = recorder
    }

    func body(_ app: Application) {
        app.get(path: "/route") { request, _ in
            await recorder.set(request.user)
            return try .success()
        }
    }
}
