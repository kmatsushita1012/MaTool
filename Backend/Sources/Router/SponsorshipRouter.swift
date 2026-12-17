import Dependencies

struct SponsorshipRouter: Router {
    @Dependency(\.sponsorshipController) private var controller

    func body(_ app: Application) {
        app.get(path: "/v1/festivals/:festivalId/sponsorships", controller.publicSponsorships)
        app.get(path: "/v1/festivals/:festivalId/sponsorships/availability", controller.availability)
        app.get(path: "/v1/advertisers/me/sponsorships", controller.advertiserSponsorships)
        app.get(path: "/v1/advertisers/me/purchases", controller.advertiserPurchases)
    }
}
