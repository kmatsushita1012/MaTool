import Dependencies

struct SponsorshipRouter: Router {
    @Dependency(\.sponsorshipController) private var controller

    func body(_ app: Application) {
        app.get(path: "/festivals/:festivalId/sponsorships", controller.publicSponsorships)
        app.get(path: "/festivals/:festivalId/sponsorships/availability", controller.availability)
        app.get(path: "/advertisers/me/sponsorships", controller.advertiserSponsorships)
        app.get(path: "/advertisers/me/purchases", controller.advertiserPurchases)
    }
}
