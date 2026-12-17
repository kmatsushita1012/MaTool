.PHONY: format format-check lint check install-swift-tools install-hooks

format:
	./scripts/swift-format.sh

format-check:
	./scripts/swift-format-check.sh

lint:
	./scripts/swift-lint.sh

check:
	./scripts/swift-check.sh

install-swift-tools:
	./scripts/install-swift-tools.sh

install-hooks:
	./scripts/install-hooks.sh
