#!/usr/bin/env python3
"""Lightweight, dependency-free checks for repository architecture rules."""

from __future__ import annotations

import argparse
import re
import sys
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable


@dataclass(frozen=True)
class Token:
    value: str
    line: int
    offset: int
    kind: str


@dataclass(frozen=True, order=True)
class Diagnostic:
    path: str
    line: int
    rule: str
    reason: str

    def __str__(self) -> str:
        return f"{self.path}:{self.line}: {self.rule}: {self.reason}"


def _skip_block_comment(source: str, start: int, line: int) -> tuple[int, int]:
    depth = 1
    index = start + 2
    while index < len(source) and depth:
        if source.startswith("/*", index):
            depth += 1
            index += 2
        elif source.startswith("*/", index):
            depth -= 1
            index += 2
        else:
            if source[index] == "\n":
                line += 1
            index += 1
    return index, line


def _string_start(source: str, index: int) -> tuple[int, int] | None:
    hash_count = 0
    while index + hash_count < len(source) and source[index + hash_count] == "#":
        hash_count += 1
    quote_index = index + hash_count
    if quote_index >= len(source) or source[quote_index] != '"':
        return None
    return hash_count, quote_index


def _skip_string(
    source: str,
    start: int,
    line: int,
    base_offset: int,
) -> tuple[int, int, list[Token]]:
    marker = _string_start(source, start)
    if marker is None:
        return start + 1, line, []

    hash_count, quote_index = marker
    quote_width = 3 if source.startswith('"""', quote_index) else 1
    quote = '"' * quote_width
    end_marker = quote + ("#" * hash_count)
    index = quote_index + quote_width
    interpolation_tokens: list[Token] = []

    while index < len(source):
        if source.startswith(end_marker, index):
            return index + len(end_marker), line, interpolation_tokens

        if source[index] == "\n":
            line += 1
            index += 1
            continue

        if source[index] == "\\":
            escape_end = index + 1
            raw_hashes = 0
            while escape_end < len(source) and source[escape_end] == "#":
                raw_hashes += 1
                escape_end += 1
            if raw_hashes == hash_count and escape_end < len(source) and source[escape_end] == "(":
                close = _find_interpolation_end(source, escape_end)
                if close is not None:
                    fragment = source[escape_end + 1 : close]
                    interpolation_tokens.extend(
                        tokenize(fragment, base_offset + escape_end + 1, line)
                    )
                    line += fragment.count("\n")
                    index = close + 1
                    continue
            if raw_hashes == hash_count:
                index = min(len(source), escape_end + 1)
                continue

        nested_marker = _string_start(source, index)
        if nested_marker is not None:
            nested_end, line, nested_tokens = _skip_string(source, index, line, base_offset)
            interpolation_tokens.extend(nested_tokens)
            index = nested_end
            continue

        index += 1

    return index, line, interpolation_tokens


def _find_interpolation_end(source: str, open_paren: int) -> int | None:
    depth = 1
    index = open_paren + 1
    line = 1
    while index < len(source):
        if source.startswith("//", index):
            newline = source.find("\n", index + 2)
            index = len(source) if newline < 0 else newline + 1
            continue
        if source.startswith("/*", index):
            index, line = _skip_block_comment(source, index, line)
            continue
        if source[index] == "#" or source[index] == '"':
            marker = _string_start(source, index)
            if marker is not None:
                index, line, _ = _skip_string(source, index, line, 0)
                continue
        if source[index] == "(":
            depth += 1
        elif source[index] == ")":
            depth -= 1
            if depth == 0:
                return index
        if source[index] == "\n":
            line += 1
        index += 1
    return None


def tokenize(source: str, base_offset: int = 0, base_line: int = 1) -> list[Token]:
    """Tokenize Swift code while ignoring comments and string contents.

    Code inside string interpolation is tokenized, so an SDK reference cannot be
    hidden inside an interpolated expression. Identifiers in prose strings and
    comments do not participate in architecture rules.
    """
    tokens: list[Token] = []
    index = 0
    line = base_line
    while index < len(source):
        if source[index].isspace():
            if source[index] == "\n":
                line += 1
            index += 1
            continue
        if source.startswith("//", index):
            newline = source.find("\n", index + 2)
            index = len(source) if newline < 0 else newline
            continue
        if source.startswith("/*", index):
            index, line = _skip_block_comment(source, index, line)
            continue

        marker = _string_start(source, index) if source[index] in {'"', "#"} else None
        if marker is not None:
            end, line, inner = _skip_string(source, index, line, base_offset)
            tokens.extend(inner)
            index = end
            continue

        char = source[index]
        if char.isalpha() or char == "_":
            end = index + 1
            while end < len(source) and (source[end].isalnum() or source[end] == "_"):
                end += 1
            tokens.append(Token(source[index:end], line, base_offset + index, "identifier"))
            index = end
            continue

        tokens.append(Token(char, line, base_offset + index, "punctuation"))
        index += 1

    return sorted(tokens, key=lambda token: token.offset)


def _is_swift_target(path: Path) -> bool:
    text = path.as_posix()
    return (
        text.startswith(("Backend/Sources/", "Backend/Tests/", "Shared/Sources/", "Shared/Tests/",
                         "iOSApp/Sources/", "iOSApp/Tests/"))
        and path.suffix == ".swift"
        and not text.startswith("Backend/Bootstrap/")
    )


def _is_database_path(path: str) -> bool:
    return path.startswith("Backend/Sources/Data/Database/")


def _is_usecase_path(path: str) -> bool:
    return path.startswith("Backend/Sources/Usecase/")


def _is_test_path(path: str) -> bool:
    return "/Tests/" in f"/{path}/"


def _is_utility_test(path: str) -> bool:
    return "/Tests/Utility/" in f"/{path}/"


def _looks_like_test_double(name: str) -> bool:
    return bool(re.search(r"(?i)(?:Mock|Spy|Stub|Fake)(?:[A-Z]|$)", name))


def _looks_like_test_only_source_type(name: str) -> bool:
    return _looks_like_test_double(name) or bool(re.match(r"^Test[A-Z]", name))


def _nominal_declarations(tokens: list[Token]) -> list[tuple[str, Token, str]]:
    declarations: list[tuple[str, Token, str]] = []
    declaration_kinds = {"actor", "class", "enum", "protocol", "struct", "typealias"}
    for index, token in enumerate(tokens[:-1]):
        if token.value in declaration_kinds and tokens[index + 1].kind == "identifier":
            declarations.append((tokens[index + 1].value, token, token.value))
    return declarations


def _imports(tokens: list[Token]) -> list[tuple[str, Token]]:
    qualifiers = {"class", "enum", "func", "struct", "typealias", "var"}
    found: list[tuple[str, Token]] = []
    for index, token in enumerate(tokens):
        if token.value != "import":
            continue
        next_index = index + 1
        while next_index < len(tokens) and tokens[next_index].value in qualifiers:
            next_index += 1
        if next_index < len(tokens) and tokens[next_index].kind == "identifier":
            found.append((tokens[next_index].value, token))
    return found


def _pairs(tokens: list[Token], value: str) -> Iterable[tuple[int, Token]]:
    for index, token in enumerate(tokens):
        if token.value == value:
            yield index, token


def _source_and_test_roots(path: str) -> tuple[str, str] | None:
    for package in ("Backend", "Shared", "iOSApp"):
        if path.startswith(package + "/Tests/"):
            return package + "/Sources", package + "/Tests"
    return None


def _is_type_reference(tokens: list[Token], index: int) -> bool:
    token = tokens[index]
    if token.kind != "identifier":
        return False
    if token.value in {"Action", "Configuration", "Error", "Key", "State", "Value"}:
        return False
    previous = tokens[index - 1].value if index else ""
    following = tokens[index + 1].value if index + 1 < len(tokens) else ""
    if previous == ".":
        return False
    if previous in {":", "->", "as", "is", "some", "any", "&"}:
        return True
    if following == "(":
        return True
    if following == "." and index + 2 < len(tokens) and tokens[index + 2].value == "self":
        return True
    return token.value.endswith(("Protocol", "UseCase", "Usecase"))


def _check_test_layout(
    root: Path,
    infos: dict[str, list[Token]],
    add: callable,
) -> None:
    mapped: dict[str, list[str]] = defaultdict(list)
    for path, tokens in infos.items():
        roots = _source_and_test_roots(path)
        if roots is None or _is_utility_test(path):
            continue

        source_root, test_root = roots
        relative = Path(path).relative_to(test_root)
        filename = relative.name
        suffix = next(
            (candidate for candidate in ("UnitTests.swift", "Tests.swift", "Test.swift") if filename.endswith(candidate)),
            None,
        )
        if suffix is None:
            add(path, 1, "test-file-name", "テスト対象外の補助 Swift ファイルは Tests/Utility/ に配置してください")
            continue

        source_name = filename[: -len(suffix)] + ".swift"
        expected = (Path(source_root) / relative.parent / source_name).as_posix()
        if not (root / expected).is_file():
            siblings = sorted(
                candidate.relative_to(root).as_posix()
                for candidate in (root / source_root).rglob("*.swift")
                if candidate.name == source_name
            )
            detail = "対応する Sources ファイルがありません"
            if siblings:
                detail += f"。配置候補: {', '.join(siblings)}"
            add(path, 1, "test-source-path", detail)
            continue
        mapped[expected].append(path)

    for source, test_paths in mapped.items():
        if len(test_paths) > 1:
            for path in sorted(test_paths):
                add(path, 1, "duplicate-test-file", f"{source} に対応するテストファイルが複数あります")


def collect_diagnostics(root: Path) -> list[Diagnostic]:
    root = root.resolve()
    paths = sorted(path for path in root.rglob("*.swift") if _is_swift_target(path.relative_to(root)))
    infos: dict[str, list[Token]] = {}
    declarations: dict[str, set[str]] = defaultdict(set)
    declaration_paths: dict[str, set[str]] = defaultdict(set)
    aliases: dict[str, Token] = {}

    for file_path in paths:
        relative = file_path.relative_to(root).as_posix()
        tokens = tokenize(file_path.read_text(encoding="utf-8"))
        infos[relative] = tokens
        for name, token, kind in _nominal_declarations(tokens):
            declarations[name].add(kind)
            declaration_paths[name].add(relative)
            if kind == "typealias":
                aliases[name] = token

    diagnostics: set[Diagnostic] = set()

    def add(path: str, line: int, rule: str, reason: str) -> None:
        diagnostics.add(Diagnostic(path, line, rule, reason))

    dynamo_names = {
        "DynamoDBAttribute",
        "DynamoDBClient",
        "DynamoDBClientTypes",
        "DynamoDBDecoder",
        "DynamoDBEncoder",
        "TransactWriteItemsInput",
        "TransactWriteItem",
        "UpdateItemInput",
        "PutItemInput",
        "DeleteItemInput",
    }
    dynamo_labels = {
        "conditionExpression",
        "expressionAttributeNames",
        "expressionAttributeValues",
        "updateExpression",
    }
    common_sdk_refs = dynamo_names | dynamo_labels
    purchase_transaction_symbols = {
        "PurchaseTransactionCondition",
        "PurchaseTransactionOperation",
        "LimitedMonetaryPurchaseTransactionDataStore",
    }
    local_aliases: dict[str, set[str]] = defaultdict(set)
    for path, tokens in infos.items():
        for index, token in _pairs(tokens, "typealias"):
            if index + 2 < len(tokens):
                alias_name = tokens[index + 1].value
                rhs = {item.value for item in tokens[index + 2 : index + 10] if item.kind == "identifier"}
                if rhs & (dynamo_names | {"AttributeValue"}):
                    local_aliases[alias_name].add(path)

    generic_database_contract_names = {
        "DataStore",
        "DataStoreFactory",
        "DataStoreFactoryKey",
        "FilterCondition",
        "QueryCondition",
        "Record",
        "RecordProtocol",
    }
    all_database_symbols = {
        name
        for name, paths_for_name in declaration_paths.items()
        if name not in generic_database_contract_names
        and any(_is_database_path(path) for path in paths_for_name)
        and len(paths_for_name) == 1
    }
    data_repository_symbols = {
        name
        for name, paths_for_name in declaration_paths.items()
        if len(paths_for_name) == 1
        and any(path.startswith("Backend/Sources/Data/Repository/") for path in paths_for_name)
    }
    backend_client_symbols = {
        name
        for name, paths_for_name in declaration_paths.items()
        if len(paths_for_name) == 1
        and any(path.startswith(("Backend/Sources/Data/Client/", "Backend/Sources/Data/Auth/")) for path in paths_for_name)
    }
    backend_controller_symbols = {
        name
        for name, paths_for_name in declaration_paths.items()
        if len(paths_for_name) == 1
        and any(path.startswith(("Backend/Sources/Controller/", "Backend/Sources/Router/", "Backend/Sources/Infrastructure/")) for path in paths_for_name)
    }

    ios_layer_symbols: dict[str, set[str]] = defaultdict(set)
    for name, paths_for_name in declaration_paths.items():
        if len(paths_for_name) != 1:
            continue
        for path in paths_for_name:
            if not path.startswith("iOSApp/Sources/"):
                continue
            component = Path(path).relative_to("iOSApp/Sources").parts[0]
            layer = component if component in {"Application", "Data", "Domain", "Presentation"} else None
            if layer:
                ios_layer_symbols[layer].add(name)

    usecase_types = {
        name
        for path, tokens in infos.items()
        if path.startswith("iOSApp/Sources/Application/")
        for name, _, kind in _nominal_declarations(tokens)
        if kind in {"class", "protocol", "struct"} and "usecase" in name.lower()
    }

    common_functions: dict[str, Token] = {}
    for path, tokens in infos.items():
        if path.startswith("iOSApp/Sources/Application/Common/"):
            for index, token in _pairs(tokens, "func"):
                if index + 1 < len(tokens) and tokens[index + 1].kind == "identifier":
                    common_functions[tokens[index + 1].value] = token

    source_protocols: dict[str, set[str]] = defaultdict(set)
    source_references: dict[str, dict[str, int]] = defaultdict(lambda: defaultdict(int))
    test_references: dict[str, dict[str, int]] = defaultdict(lambda: defaultdict(int))
    for path, tokens in infos.items():
        if "/Sources/" in path:
            module = path.split("/Sources/", 1)[0]
            for name, _, kind in _nominal_declarations(tokens):
                if kind == "protocol":
                    source_protocols[module].add(name)
            for token in tokens:
                if token.kind == "identifier":
                    source_references[module][token.value] += 1
        elif "/Tests/" in path:
            module = path.split("/Tests/", 1)[0]
            for token in tokens:
                if token.kind == "identifier":
                    test_references[module][token.value] += 1

    test_only_implementations: list[tuple[str, Token, str]] = []
    for path, tokens in infos.items():
        if "/Sources/" not in path:
            continue
        module = path.split("/Sources/", 1)[0]
        protocols = source_protocols[module]
        for index, token in enumerate(tokens[:-2]):
            if token.value not in {"class", "struct", "enum"} or tokens[index + 1].kind != "identifier":
                continue
            name = tokens[index + 1].value
            if _looks_like_test_only_source_type(name):
                continue
            header_end = next(
                (cursor for cursor in range(index + 2, len(tokens)) if tokens[cursor].value == "{"),
                len(tokens),
            )
            header = tokens[index + 2 : header_end]
            if not any(part.value == ":" for part in header):
                continue
            conformances = {part.value for part in header if part.kind == "identifier"} & protocols
            if not conformances:
                continue
            if any(part.value == "main" for part in tokens[max(0, index - 3) : index]):
                continue
            if any(part.value in {"public", "open", "package"} for part in tokens[max(0, index - 4) : index]):
                continue
            if source_references[module][name] == 1 and test_references[module][name] > 0:
                test_only_implementations.append((path, token, name))

    for path, tokens in infos.items():
        modules = _imports(tokens)
        module_names = {name for name, _ in modules}
        in_database = _is_database_path(path)
        purchase_transaction_exception = path == "Backend/Sources/Data/Repository/PurchaseRepository.swift"
        check_dynamodb_boundary = path.startswith(("Backend/Sources/", "Shared/Sources/"))

        # XCTest is rejected in source and test targets, including qualified,
        # conditional, and attributed imports. Comments and ordinary strings
        # are absent from the token stream.
        for token in tokens:
            if token.kind != "identifier":
                continue
            if token.value == "XCTest" or token.value.startswith(("XCTest", "XCTAssert", "XCTFail", "XCTSkip", "XCTUnwrap", "XCTExpect")):
                add(path, token.line, "swift-testing-only", "XCTest API は使用せず Swift Testing を使用してください")

        # DynamoDB-specific types and expression labels belong only to the
        # Backend Database implementation. S3 and Cognito modules are allowed
        # in their Client/Auth adapters.
        for module, token in modules:
            if module == "AWSDynamoDB" and check_dynamodb_boundary and not in_database:
                add(path, token.line, "dynamodb-import-boundary", "AWSDynamoDB import は Backend/Sources/Data/Database/ 内に限定してください")
            if _is_usecase_path(path) and (module.startswith("AWS") or module.startswith("Smithy")):
                add(path, token.line, "usecase-sdk-boundary", "Usecase から AWS SDK を import できません")
            if path.startswith("Shared/Sources/") and (
                module == "Backend" or module.startswith(("AWS", "Smithy", "Data", "Database", "Repository", "Client"))
            ):
                add(path, token.line, "shared-dependency-boundary", f"Shared から {module} を import できません")

        for token in tokens:
            if token.kind != "identifier":
                continue
            name = token.value
            if (
                name in {
                    "LimitedMonetaryPurchaseTransactionDataStore",
                    "LimitedMonetaryPurchaseTransactionDataStoreFactory",
                    "PurchaseTransactionCondition",
                    "PurchaseTransactionOperation",
                }
                and path.startswith("Backend/Sources/")
                and not in_database
                and not purchase_transaction_exception
            ):
                add(path, token.line, "purchase-transaction-boundary", "購入専用 transaction API は PurchaseRepository 以外で利用できません")
            is_attribute_value = name == "AttributeValue" and "AttributeValue" not in declaration_paths
            if (
                check_dynamodb_boundary
                and not in_database
                and (name in common_sdk_refs or is_attribute_value)
            ):
                # A project-local type with the same name is not an SDK symbol.
                if name not in declaration_paths or name in dynamo_labels:
                    add(path, token.line, "dynamodb-type-boundary", f"{name} は Database 境界の外で参照できません")
            if (
                check_dynamodb_boundary
                and not in_database
                and name in local_aliases
                and any(_is_database_path(source) for source in local_aliases[name])
            ):
                add(path, token.line, "dynamodb-type-alias-boundary", f"Database 内の SDK 別名 {name} は境界外へ露出できません")
            if check_dynamodb_boundary and not in_database and name in {"transactWrite", "transactWriteItems", "updateItem", "putItem", "deleteItem"}:
                add(path, token.line, "dynamodb-operation-boundary", f"SDK 固有操作 {name} は Database 内に限定してください")
            if (
                path.startswith("Backend/Sources/")
                and not in_database
                and name == "writeAtomically"
                and not purchase_transaction_exception
            ):
                add(path, token.line, "purchase-transaction-boundary", "購入専用の原子的書き込みは PurchaseRepository に限定してください")

        if path.startswith("Backend/Sources/Data/Repository/"):
            for token in tokens:
                if token.kind == "identifier" and token.value in all_database_symbols:
                    if not (purchase_transaction_exception and token.value in purchase_transaction_symbols):
                        add(path, token.line, "repository-datastore-boundary", f"Repository は Database 実装 {token.value} に依存できません")

        if path.startswith("Backend/Sources/Controller/"):
            for token in tokens:
                if token.kind == "identifier" and token.value in data_repository_symbols | backend_client_symbols:
                    add(path, token.line, "controller-boundary", f"Controller は Repository / Client {token.value} を直接利用できません")

        if _is_usecase_path(path):
            for token in tokens:
                if token.kind == "identifier" and token.value in backend_controller_symbols:
                    add(path, token.line, "usecase-http-boundary", f"Usecase は HTTP / Router / Infrastructure 型 {token.value} に依存できません")

        if path.startswith("Shared/Sources/"):
            for token in tokens:
                if token.kind == "identifier" and (
                    token.value in data_repository_symbols | backend_client_symbols | backend_controller_symbols
                ):
                    add(path, token.line, "shared-dependency-boundary", f"Shared は Backend 型 {token.value} に依存できません")

        # iOS layer direction checks use unambiguous names declared in the
        # corresponding source layer. Ambiguous names are left to review.
        if path.startswith("iOSApp/Sources/"):
            relative = Path(path).relative_to("iOSApp/Sources")
            source_layer = relative.parts[0] if relative.parts else ""
            forbidden_layers: list[str] = []
            if source_layer == "Presentation":
                forbidden_layers = ["Data"]
            elif source_layer == "Application":
                forbidden_layers = ["Presentation"]
            elif source_layer == "Data":
                forbidden_layers = ["Presentation", "Application"]
            elif source_layer == "Domain":
                forbidden_layers = ["Presentation", "Application", "Data"]
            for forbidden in forbidden_layers:
                forbidden_names = ios_layer_symbols[forbidden]
                for index, token in enumerate(tokens):
                    if token.kind == "identifier" and token.value in forbidden_names and _is_type_reference(tokens, index):
                        paths_for_name = declaration_paths.get(token.value, set())
                        if len(paths_for_name) == 1:
                            add(path, token.line, "ios-layer-boundary", f"{source_layer} から {forbidden} 型 {token.value} を参照できません")

            if source_layer == "Application" and "Common" not in relative.parts:
                local_types = {
                    name for name, _, _ in _nominal_declarations(tokens)
                }
                for token in tokens:
                    if token.kind == "identifier" and token.value in usecase_types and token.value not in local_types:
                        add(path, token.line, "usecase-dependency-boundary", f"UseCase から別 UseCase {token.value} を参照できません")

            if "Common" in relative.parts:
                for name, token, kind in _nominal_declarations(tokens):
                    if kind in {"actor", "class", "enum", "protocol", "struct", "typealias"}:
                        add(path, token.line, "application-common-function-only", "Application/Common には関数だけを定義してください")
                for index, token in _pairs(tokens, "@"):
                    if index + 1 < len(tokens) and tokens[index + 1].value == "Dependency":
                        add(path, token.line, "application-common-di", "Application/Common で DI 登録・依存注入を行わないでください")

        if "Tests" in Path(path).parts and not _is_utility_test(path):
            for name, token, kind in _nominal_declarations(tokens):
                if kind in {"class", "struct", "enum"} and _looks_like_test_double(name):
                    add(path, token.line, "test-double-location", f"テスト用 {name} は Tests/Utility/ に移してください")

        if path.startswith(("Backend/Sources/", "Shared/Sources/", "iOSApp/Sources/")):
            for name, token, kind in _nominal_declarations(tokens):
                if kind in {"class", "struct", "enum"} and _looks_like_test_only_source_type(name):
                    if "Preview" not in name and "Previews" not in Path(path).parts:
                        add(path, token.line, "test-double-in-sources", f"本番 Sources にテスト用候補 {name} を置けません")

        for implementation_path, implementation_token, name in test_only_implementations:
            if implementation_path == path:
                add(path, implementation_token.line, "test-double-in-sources", f"テストでのみ利用する {name} は本番 Sources に置けません")

        if path.startswith("iOSApp/Sources/"):
            for index, token in enumerate(tokens[:-3]):
                if (
                    token.value == "authProvider"
                    and tokens[index + 1].value == "."
                    and tokens[index + 2].value == "initialize"
                    and tokens[index + 3].value == "("
                    and path != "iOSApp/Sources/Application/LaunchSceneUseCase.swift"
                ):
                    add(path, token.line, "auth-initialize-on-launch", "authProvider.initialize() は LaunchSceneUseCase に限定してください")

        if path.startswith("iOSApp/Sources/Application/Common/"):
            continue

        # Shared helpers may be called only from Application UseCases.
        if path.startswith("iOSApp/Sources/") and not path.startswith("iOSApp/Sources/Application/"):
            for token in tokens:
                if token.kind == "identifier" and token.value in common_functions:
                    add(path, token.line, "application-common-usage", f"Application/Common 関数 {token.value} は UseCase からのみ利用できます")

        # Catch the direct, side-effect-free child DelegateAction relay form.
        code_tokens = [token.value for token in tokens]
        for index in range(len(code_tokens) - 10):
            if code_tokens[index : index + 3] != ["case", "let", "."]:
                continue
            cursor = index + 3
            if cursor + 6 >= len(code_tokens) or code_tokens[cursor + 1] != "(":
                continue
            if code_tokens[cursor + 2 : cursor + 5] != [".", "delegate", "("]:
                continue
            action = code_tokens[cursor + 5]
            if not re.fullmatch(r"[A-Za-z_]\w*", action) or code_tokens[cursor + 6 : cursor + 8] != [")", ")"]:
                continue
            case_end = cursor + 8
            while case_end < len(code_tokens) and code_tokens[case_end] != ":":
                case_end += 1
            body = code_tokens[case_end + 1 : case_end + 80]
            if "." in body and "delegate" in body and action in body and "send" in body:
                if "state" not in body and "catch" not in body:
                    add(path, tokens[index].line, "delegate-action-relay", "子 DelegateAction を親 DelegateAction へ単純に包み直して再送できません")

    for path, tokens in infos.items():
        if path.startswith("Backend/Sources/Data/Database/DataStore.swift"):
            allowed = {"delete", "get", "put", "query", "scan", "save", "update"}
            for index, token in _pairs(tokens, "func"):
                if index + 1 < len(tokens) and tokens[index + 1].kind == "identifier":
                    name = tokens[index + 1].value
                    if name not in allowed:
                        add(path, token.line, "datastore-generic-api", f"DataStore API {name} は汎用操作に限定してください")
                    if name.lower().startswith(("transact", "transaction")):
                        add(path, token.line, "datastore-transaction-api", "DataStore に専用 transaction API を追加できません")

    # Common functions declared in a Common file cannot be called from another
    # layer or from a non-UseCase application file.
    for path, tokens in infos.items():
        if not path.startswith("iOSApp/Sources/") or "/Application/Common/" in f"/{path}/":
            continue
        if path.startswith("iOSApp/Sources/Application/") and re.search(r"(?i)(?:usecase)", path):
            continue
        for token in tokens:
            if token.kind == "identifier" and token.value in common_functions:
                add(path, token.line, "application-common-usage", f"Application/Common 関数 {token.value} は UseCase からのみ利用できます")

    _check_test_layout(root, infos, add)
    return sorted(diagnostics)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path.cwd(), help="Repository root to inspect")
    args = parser.parse_args()
    diagnostics = collect_diagnostics(args.root)
    for diagnostic in diagnostics:
        print(diagnostic)
    if diagnostics:
        print(f"Swift architecture lint found {len(diagnostics)} violation(s).", file=sys.stderr)
        return 1
    print("Swift architecture lint passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
