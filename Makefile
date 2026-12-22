.PHONY: app universal run install test bench clean

app:
	./scripts/build-app.sh

universal:
	./scripts/build-app.sh --universal
	ditto -c -k --keepParent dist/Crisp.app dist/Crisp-macos-universal.zip
	shasum -a 256 dist/Crisp-macos-universal.zip

run: app
	open dist/Crisp.app --args --show

install: app
	rm -rf /Applications/Crisp.app
	cp -R dist/Crisp.app /Applications/Crisp.app
	@echo "Installed to /Applications/Crisp.app"

test:
	cargo test --release

bench:
	cargo run --release --example bench_search

clean:
	cargo clean
	rm -rf dist macos/Crisp/.build
