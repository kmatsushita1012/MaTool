import tempfile
import unittest
from pathlib import Path

from scripts.swift_architecture_lint import collect_diagnostics


class SwiftArchitectureLintTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def write(self, path, content):
        file_path = self.root / path
        file_path.parent.mkdir(parents=True, exist_ok=True)
        file_path.write_text(content, encoding="utf-8")

    def diagnostics(self):
        return collect_diagnostics(self.root)

    def rules(self):
        return {diagnostic.rule for diagnostic in self.diagnostics()}

    def test_database_and_generic_repository_usage_are_allowed(self):
        self.write(
            "Backend/Sources/Data/Database/DynamoStore.swift",
            """
            @preconcurrency import AWSDynamoDB
            struct DynamoStore {
                let client: DynamoDBClient
                let item: DynamoDBClientTypes.AttributeValue
            }
            """,
        )
        self.write(
            "Backend/Sources/Data/Client/CloudClients.swift",
            """
            import AWSS3
            import AWSCognitoIdentityProvider
            struct CloudClients {}
            """,
        )
        self.write(
            "Backend/Sources/Data/Repository/StoreRepository.swift",
            """
            import Shared
            struct StoreRepository {
                let store: DataStore
                func find() -> Record<Store>? {
                    let condition = QueryCondition.equals("pk", "STORE#1")
                    return nil
                }
            }
            """,
        )
        self.write("Shared/Sources/Entity/Store.swift", "struct Store {}")

        self.assertEqual(self.diagnostics(), [])

    def test_dynamodb_import_types_aliases_and_expression_labels_are_rejected_outside_database(self):
        self.write(
            "Backend/Sources/Data/Database/DatabaseTypes.swift",
            """
            import AWSDynamoDB
            typealias RawAttribute = DynamoDBClientTypes.AttributeValue
            """,
        )
        self.write(
            "Backend/Sources/Data/Repository/StoreRepository.swift",
            """
            import AWSDynamoDB
            struct StoreRepository {
                let value: RawAttribute
                func update() {
                    database.updateItem(conditionExpression: "attribute_exists(pk)")
                }
            }
            """,
        )

        rules = self.rules()
        self.assertIn("dynamodb-import-boundary", rules)
        self.assertIn("dynamodb-type-boundary", rules)
        self.assertIn("dynamodb-type-alias-boundary", rules)
        self.assertIn("dynamodb-operation-boundary", rules)

    def test_purchase_repository_may_use_limited_storage_neutral_transactions(self):
        self.write(
            "Backend/Sources/Data/Database/PurchaseTransactionDataStore.swift",
            "enum PurchaseTransactionCondition {}\nenum PurchaseTransactionOperation {}\nprotocol LimitedMonetaryPurchaseTransactionDataStore {}",
        )
        self.write(
            "Backend/Sources/Data/Repository/PurchaseRepository.swift",
            """
            struct PurchaseRepository {
                let store: any LimitedMonetaryPurchaseTransactionDataStore
                func savePurchase() async throws {
                    let operation: PurchaseTransactionOperation = .init()
                    try await store.writeAtomically([operation])
                }
            }
            """,
        )
        self.assertEqual(self.diagnostics(), [])

    def test_purchase_transaction_exception_does_not_allow_dynamodb_leakage(self):
        self.write(
            "Backend/Sources/Data/Database/PurchaseTransactionDataStore.swift",
            "enum PurchaseTransactionCondition {}\nenum PurchaseTransactionOperation {}\nprotocol LimitedMonetaryPurchaseTransactionDataStore {}",
        )
        self.write(
            "Backend/Sources/Data/Repository/PurchaseRepository.swift",
            """
            import AWSDynamoDB
            struct PurchaseRepository {
                let store: any LimitedMonetaryPurchaseTransactionDataStore
                let attribute: DynamoDBClientTypes.AttributeValue
                func save() async throws {
                    store.updateItem(conditionExpression: "attribute_exists(pk)")
                    try await store.transactWrite([])
                }
            }
            """,
        )
        rules = self.rules()
        self.assertIn("dynamodb-import-boundary", rules)
        self.assertIn("dynamodb-type-boundary", rules)
        self.assertIn("dynamodb-operation-boundary", rules)

    def test_transaction_exception_does_not_apply_to_other_repositories(self):
        self.write(
            "Backend/Sources/Data/Database/PurchaseTransactionDataStore.swift",
            "enum PurchaseTransactionOperation {}\nprotocol LimitedMonetaryPurchaseTransactionDataStore {}",
        )
        self.write(
            "Backend/Sources/Data/Repository/StoreRepository.swift",
            """
            struct StoreRepository {
                let store: any LimitedMonetaryPurchaseTransactionDataStore
                func create() async throws {
                    try await store.writeAtomically([])
                }
            }
            """,
        )
        rules = self.rules()
        self.assertIn("repository-datastore-boundary", rules)
        self.assertIn("purchase-transaction-boundary", rules)

    def test_comments_and_plain_strings_do_not_trigger_rules_but_interpolation_is_scanned(self):
        self.write(
            "Shared/Sources/Entity/Store.swift",
            """
            // DynamoDBEncoder and XCTest are examples only.
            struct Store {
                let documentation = "AWSDynamoDB DynamoDBTransactionOperation XCTest"
                let description = "value: \\(DynamoDBEncoder())"
            }
            """,
        )
        self.assertIn("dynamodb-type-boundary", self.rules())

        (self.root / "Shared/Sources/Entity/Store.swift").write_text(
            """
            // DynamoDBEncoder and XCTest are examples only.
            struct Store {
                let documentation = "AWSDynamoDB DynamoDBTransactionOperation XCTest"
            }
            """,
            encoding="utf-8",
        )
        self.assertEqual(self.diagnostics(), [])

    def test_a_local_attribute_value_type_is_not_assumed_to_be_the_sdk_type(self):
        self.write(
            "Shared/Sources/Entity/AttributeValue.swift",
            """
            struct AttributeValue {}
            struct Container {
                let value: AttributeValue
            }
            """,
        )
        self.assertEqual(self.diagnostics(), [])

    def test_xctest_imports_and_symbols_are_rejected_but_swift_testing_is_allowed(self):
        self.write("Shared/Sources/Entity/Thing.swift", "struct Thing {}")
        self.write(
            "Shared/Tests/Entity/ThingTests.swift",
            """
            @preconcurrency import XCTest
            import Testing
            #if canImport(XCTest)
            let expectation: XCTestExpectation? = nil
            #endif
            #expect(true)
            """,
        )
        self.assertIn("swift-testing-only", self.rules())

        (self.root / "Shared/Tests/Entity/ThingTests.swift").write_text(
            "import Testing\n#expect(true)\n",
            encoding="utf-8",
        )
        self.assertEqual(self.diagnostics(), [])

    def test_test_layout_rejects_misplaced_and_duplicate_tests(self):
        self.write("Shared/Sources/Entity/Thing.swift", "struct Thing {}")
        self.write("Shared/Tests/Entity/ThingTest.swift", "import Testing\n")
        self.write("Shared/Tests/Entity/ThingTests.swift", "import Testing\n")
        self.write("Shared/Tests/Utility/ServiceMock.swift", "struct ServiceMock {}")
        self.write("Shared/Tests/Entity/ServiceStub.swift", "struct ServiceStub {}")

        rules = self.rules()
        self.assertIn("duplicate-test-file", rules)
        self.assertIn("test-file-name", rules)
        self.assertIn("test-double-location", rules)

    def test_sources_reject_test_named_and_test_only_protocol_implementations(self):
        self.write(
            "Shared/Sources/Entity/DateFetcher.swift",
            """
            protocol DateFetching {}
            struct DateFetcher: DateFetching {}
            struct TestDateFetcher: DateFetching {}
            """,
        )
        self.write(
            "Shared/Tests/Entity/DateFetcherTests.swift",
            """
            import Testing
            let dateFetcher: DateFetcher? = nil
            let testDateFetcher: TestDateFetcher? = nil
            """,
        )
        self.assertIn("test-double-in-sources", self.rules())

    def test_backend_layer_boundaries_are_enforced(self):
        self.write("Backend/Sources/Data/Repository/AccountRepository.swift", "struct AccountRepository {}")
        self.write("Backend/Sources/Data/Client/ImageClient.swift", "struct ImageClient {}")
        self.write("Backend/Sources/Router/RouterPayload.swift", "struct RouterPayload {}")
        self.write(
            "Backend/Sources/Controller/Controller.swift",
            """
            struct Controller {
                let repository: AccountRepository
                let client: ImageClient
            }
            """,
        )
        self.write(
            "Backend/Sources/Usecase/UseCase.swift",
            """
            import AWSS3
            struct UseCase {
                let payload: RouterPayload
            }
            """,
        )
        self.write("Shared/Sources/Entity/BackendReference.swift", "struct BackendReference { let payload: RouterPayload }")

        rules = self.rules()
        self.assertIn("controller-boundary", rules)
        self.assertIn("usecase-sdk-boundary", rules)
        self.assertIn("usecase-http-boundary", rules)
        self.assertIn("shared-dependency-boundary", rules)

    def test_ios_layer_and_usecase_dependencies_are_checked(self):
        self.write("iOSApp/Sources/Data/Client/PhotoClient.swift", "struct PhotoClient {}")
        self.write("iOSApp/Sources/Presentation/View/Screen.swift", "struct Screen { let client: PhotoClient }")
        self.write("iOSApp/Sources/Presentation/View/ScreenModel.swift", "struct ScreenModel {}")
        self.write(
            "iOSApp/Sources/Application/FirstUseCase.swift",
            """
            struct FirstUseCase {
                let screen: ScreenModel
                let next: SecondUseCase
            }
            """,
        )
        self.write("iOSApp/Sources/Application/SecondUseCase.swift", "struct SecondUseCase {}")
        self.write("iOSApp/Sources/Data/Client/UseCaseDependent.swift", "struct UseCaseDependent { let useCase: FirstUseCase }")
        self.write("iOSApp/Sources/Domain/Entity/Photo.swift", "struct Photo { let client: PhotoClient }")

        rules = self.rules()
        self.assertIn("ios-layer-boundary", rules)
        self.assertIn("usecase-dependency-boundary", rules)

    def test_application_common_only_contains_functions_and_is_used_by_usecases(self):
        self.write(
            "iOSApp/Sources/Application/Common/SharedWork.swift",
            """
            struct SharedState {}
            @Dependency(SharedKey.self) var dependency
            func sharedWork() {}
            """,
        )
        self.write("iOSApp/Sources/Presentation/View/Screen.swift", "struct Screen { func run() { sharedWork() } }")

        rules = self.rules()
        self.assertIn("application-common-function-only", rules)
        self.assertIn("application-common-di", rules)
        self.assertIn("application-common-usage", rules)

    def test_auth_initialization_and_simple_delegate_relay_are_rejected(self):
        self.write(
            "iOSApp/Sources/Application/OtherUseCase.swift",
            """
            struct OtherUseCase {
                func reload() { try authProvider.initialize() }
            }
            """,
        )
        self.write(
            "iOSApp/Sources/Presentation/View/ParentFeature.swift",
            """
            switch action {
            case let .child(.delegate(action)):
                return .send(.delegate(.child(action)))
            default:
                return .none
            }
            """,
        )
        self.write(
            "iOSApp/Sources/Presentation/Feature/UnexpectedInitialization.swift",
            "struct UnexpectedInitialization { func run() { try authProvider.initialize() } }",
        )

        rules = self.rules()
        self.assertIn("auth-initialize-on-launch", rules)
        self.assertIn("delegate-action-relay", rules)

    def test_datastore_rejects_business_specific_and_transaction_methods(self):
        self.write(
            "Backend/Sources/Data/Database/DataStore.swift",
            """
            protocol DataStore {
                func get()
                func query()
                func purchaseHistory()
                func transactWrite()
            }
            """,
        )

        rules = self.rules()
        self.assertIn("datastore-generic-api", rules)
        self.assertIn("datastore-transaction-api", rules)


if __name__ == "__main__":
    unittest.main()
