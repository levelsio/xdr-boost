PREFIX ?= /usr/local
BINARY = xdr-boost
BUILD_DIR = .build
APP = $(BUILD_DIR)/XDR Boost.app
APP_DIR ?= /Applications

.PHONY: build app install-app install uninstall clean launch-agent remove-agent

build:
	@mkdir -p $(BUILD_DIR)
	swiftc -O -o $(BUILD_DIR)/$(BINARY) Sources/*.swift \
		-framework Cocoa -framework MetalKit -framework Metal

app:
	rm -rf "$(APP)"
	@mkdir -p "$(APP)/Contents/MacOS"
	swiftc -O -o "$(APP)/Contents/MacOS/$(BINARY)" Sources/*.swift \
		-framework Cocoa -framework MetalKit -framework Metal
	cp Info.plist "$(APP)/Contents/Info.plist"
	codesign --force --sign - "$(APP)"

install-app: app
	rm -rf "$(APP_DIR)/XDR Boost.app"
	ditto "$(APP)" "$(APP_DIR)/XDR Boost.app"

install: build
	install -d $(PREFIX)/bin
	install -m 755 $(BUILD_DIR)/$(BINARY) $(PREFIX)/bin/$(BINARY)

uninstall: remove-agent
	rm -f $(PREFIX)/bin/$(BINARY)

# Install LaunchAgent to start on login
launch-agent: install
	@mkdir -p ~/Library/LaunchAgents
	@sed "s|__BINARY__|$(PREFIX)/bin/$(BINARY)|g" \
		com.xdr-boost.agent.plist > ~/Library/LaunchAgents/com.xdr-boost.agent.plist
	launchctl load ~/Library/LaunchAgents/com.xdr-boost.agent.plist
	@echo "xdr-boost will now start on login"

remove-agent:
	-launchctl unload ~/Library/LaunchAgents/com.xdr-boost.agent.plist 2>/dev/null
	rm -f ~/Library/LaunchAgents/com.xdr-boost.agent.plist

clean:
	rm -rf $(BUILD_DIR)
