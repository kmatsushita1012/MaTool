//
//  DistrictRouter.swift
//  matool-backend
//
//  Created by 松下和也 on 2025/11/22.
//

import Dependencies

struct DistrictRouter: Router {
    @Dependency(DistrictControllerKey.self) var districtController
    @Dependency(RouteControllerKey.self) var routeController
    @Dependency(LocationControllerKey.self) var locationController
    @Dependency(SceneControllerKey.self) var sceneController
    
    func body(_ app: Application) {
        // MARK: - Scene
        app.get(path: "/v2/districts/:districtId/launch", sceneController.launchDistrict)
        app.get(path: "/v2/districts/:districtId/launch-festival", sceneController.launchFestival)
        // Deprecated: 新しいクライアントは /v2/districts/:districtId/launch を使用する。旧APIは410 Goneを返す。
        app.get(path: "/districts/:districtId/launch") { _, _ in .gone() }
        // Deprecated: 新しいクライアントは /v2/districts/:districtId/launch-festival を使用する。旧APIは410 Goneを返す。
        app.get(path: "/districts/:districtId/launch-festival") { _, _ in .gone() }
        // MARK: - Route
        app.get(path: "/v1/districts/:districtId/route-history", routeController.history)
        app.get(path: "/v2/districts/:districtId/routes", routeController.query)
        app.get(path: "/districts/:districtId/routes") { _, _ in .gone() }
        app.post(path: "/districts/:districtId/routes", routeController.post)
        // MARK: - Location
        app.get(path: "/districts/:districtId/locations", locationController.get)
        app.put(path: "/districts/:districtId/locations", locationController.put)
        app.delete(path: "/districts/:districtId/locations", locationController.delete)
        // MARK: - HQ District
        app.put(path: "/v2/districts/:districtId/core", districtController.updateDistrict)
        app.put(path: "/districts/:districtId/core") { _, _ in .gone() }
        app.post(path: "/districts/:districtId/reissue", districtController.postReissue)
        // MARK: - District
        app.get(path: "/districts/:districtId", districtController.get)
        app.put(path: "/districts/:districtId", districtController.put)
    }
}
