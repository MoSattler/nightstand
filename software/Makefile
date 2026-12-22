APP = build/nightstand.app
# A signature that stays the same lets the app read its own keys after each build.
SIGN ?= $(shell security find-identity -v -p codesigning | grep -q 'Apple Development' && echo 'Apple Development' || echo -)

.PHONY: app open demo test

app:
	swift build -c release --product Nightstand
	mkdir -p $(APP)/Contents/MacOS
	cp "$$(swift build -c release --show-bin-path)/Nightstand" $(APP)/Contents/MacOS/
	cp mac/Info.plist $(APP)/Contents/
	codesign --force --sign "$(SIGN)" $(APP)

open: app
	open $(APP)

# With a made-up library, without servers.
demo: app
	open -n $(APP) --args --demo

test:
	swift test
