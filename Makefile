BIN := target/release/rex-workspaces

build:
	cargo build --release

install: build
	mkdir -p bin
	cp $(BIN) bin/rex-workspaces
	bin/rex-workspaces install

test: build
	cargo test --release --quiet
	luajit test/unit.lua
	test/e2e.sh

lint:
	stylua --check init.lua lib test/unit.lua
	luacheck -q init.lua lib test/unit.lua
	cargo fmt --check
	cargo clippy --release --all-targets -- -D warnings

install-windows:
	@set -eu; \
	win() { wslpath "$$(cmd.exe /c "echo %$$1%" 2>/dev/null | tr -d '\r')"; }; \
	tmp=$$(win TEMP); appdata=$$(win APPDATA); \
	[ -d "$$tmp" ] && [ -d "$$appdata" ] || { echo "install-windows runs in WSL with Windows interop" >&2; exit 1; }; \
	build="$$tmp/rex-workspaces-build"; dir="$$appdata/rex/rex-workspaces"; \
	rm -rf "$$build" && mkdir -p "$$build"; \
	git ls-files -co --exclude-standard -z | xargs -0 cp --parents -t "$$build"; \
	(cd "$$build" && cargo.exe build --release); \
	rm -rf "$$dir" && mkdir -p "$$dir/bin"; \
	cp -R init.lua lib schema.json examples "$$dir/"; \
	cp "$$build/target/release/rex-workspaces.exe" "$$dir/bin/"; \
	cd "$$dir" && powershell.exe -NoProfile -Command '$$env:REX_WORKSPACES_NO_EXAMPLE = "1"; & .\bin\rex-workspaces.exe install'

.PHONY: build install install-windows test lint
