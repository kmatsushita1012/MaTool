import AppStoreServerLibrary

actor AppStoreSignedDataVerifierSpy {
    private let transactionResults: [String: VerificationResult<JWSTransactionDecodedPayload>]
    private let renewalInfoResults: [String: VerificationResult<JWSRenewalInfoDecodedPayload>]
    private(set) var signedTransactions: [String] = []
    private(set) var signedRenewalInfos: [String] = []

    init(
        transactionResults: [String: VerificationResult<JWSTransactionDecodedPayload>],
        renewalInfoResults: [String: VerificationResult<JWSRenewalInfoDecodedPayload>]
    ) {
        self.transactionResults = transactionResults
        self.renewalInfoResults = renewalInfoResults
    }

    func verifyTransaction(_ signedTransaction: String) -> VerificationResult<JWSTransactionDecodedPayload> {
        signedTransactions.append(signedTransaction)
        return transactionResults[signedTransaction] ?? .invalid(.INVALID_JWT_FORMAT)
    }

    func verifyRenewalInfo(_ signedRenewalInfo: String) -> VerificationResult<JWSRenewalInfoDecodedPayload> {
        signedRenewalInfos.append(signedRenewalInfo)
        return renewalInfoResults[signedRenewalInfo] ?? .invalid(.INVALID_JWT_FORMAT)
    }
}
