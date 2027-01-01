XCB = xcodebuild -project Unbar.xcodeproj -scheme Unbar -derivedDataPath build/dd -quiet

.PHONY: run app test test-app test-core test-soar clean
project: ; @xcodegen generate --quiet

run: project            ## debug build, then launch
	$(XCB) -configuration Debug build
	open build/dd/Build/Products/Debug/Unbar.app

app: project            ## universal release build -> build/Unbar.app
	$(XCB) -configuration Release ONLY_ACTIVE_ARCH=NO build
	rm -rf build/Unbar.app && ditto build/dd/Build/Products/Release/Unbar.app build/Unbar.app

test:                   ## everything, in parallel
	@$(MAKE) -j3 test-app test-core test-soar
test-app: project ; $(XCB) -configuration Debug test
test-core: ; cd core && go vet ./... && go test ./cmd/... && ../scripts/test-go.sh . 8
test-soar: ; scripts/test-go.sh third_party/soar 12

clean: ; rm -rf build Unbar.xcodeproj
