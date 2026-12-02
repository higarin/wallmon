# Build, bundle and manage the wallmon v1 resident app (see docs/v1-design.md section 8).

LABEL        := com.higarin.wallmon.app
BUNDLE_ID    := com.higarin.wallmon
APP          := build/wallmon.app
INSTALL_APP  := $(HOME)/Applications/wallmon.app
AGENT_PLIST  := $(HOME)/Library/LaunchAgents/$(LABEL).plist
DOMAIN       := gui/$(shell id -u)
SERVICE      := $(DOMAIN)/$(LABEL)

.PHONY: all build bundle install restart uninstall test fallback-wallpaper clean

all: bundle

build:
	swift build -c release

# Assemble build/wallmon.app and sign it after Info.plist is in place, so the plist is sealed.
bundle: build
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	cp .build/release/wallmon $(APP)/Contents/MacOS/wallmon
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	codesign --force --sign - --identifier $(BUNDLE_ID) $(APP)

# Copy the app to ~/Applications, write the LaunchAgent with __HOME__ expanded,
# then load it if launchd does not know it yet, or restart it if it does.
install: bundle
	mkdir -p $(HOME)/Applications $(HOME)/Library/LaunchAgents $(HOME)/Library/Logs
	rm -rf $(INSTALL_APP)
	ditto $(APP) $(INSTALL_APP)
	sed 's|__HOME__|$(HOME)|g' Resources/$(LABEL).plist > $(AGENT_PLIST)
	plutil -lint $(AGENT_PLIST)
	@if launchctl print $(SERVICE) >/dev/null 2>&1; then \
		echo "launchctl kickstart -k $(SERVICE)"; \
		launchctl kickstart -k $(SERVICE); \
	else \
		echo "launchctl bootstrap $(DOMAIN) $(AGENT_PLIST)"; \
		launchctl bootstrap $(DOMAIN) $(AGENT_PLIST); \
	fi

restart:
	launchctl kickstart -k $(SERVICE)

uninstall:
	-launchctl bootout $(SERVICE)
	rm -f $(AGENT_PLIST)
	rm -rf $(INSTALL_APP)

test:
	swift test

# Re-run after changing background or label; the resident app never touches the system wallpaper.
fallback-wallpaper: build
	.build/release/wallmon --write-fallback-wallpaper

clean:
	rm -rf build
