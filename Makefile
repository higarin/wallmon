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

# Copy the app to ~/Applications, then make launchd run it with the current LaunchAgent plist
# (__HOME__ expanded). An unchanged, already-registered plist only needs a restart. Otherwise:
#   1. move the new plist into place first, so the file on disk is always the desired definition
#      and the next login loads it even if a later step fails;
#   2. bootout the old registration and wait until launchd has really dropped it (bootout can
#      return before the job is gone, and bootstrap fails while it still exists);
#   3. bootstrap from the installed path, which launchd keeps as the job's source.
# If a step fails, make stops with the plist already current and the agent possibly unregistered;
# rerunning `make install` sees the unregistered agent and bootstraps it, so file and registration
# converge. Bootstrapping before moving the file would instead register a job whose plist path
# could still hold the old definition.
install: bundle
	mkdir -p $(HOME)/Applications $(HOME)/Library/LaunchAgents $(HOME)/Library/Logs
	rm -rf $(INSTALL_APP)
	ditto $(APP) $(INSTALL_APP)
	sed 's|__HOME__|$(HOME)|g' Resources/$(LABEL).plist > $(AGENT_PLIST).new
	plutil -lint $(AGENT_PLIST).new
	@set -e; \
	if launchctl print $(SERVICE) >/dev/null 2>&1; then registered=1; else registered=0; fi; \
	if [ $$registered = 1 ] && cmp -s $(AGENT_PLIST).new $(AGENT_PLIST); then \
		rm -f $(AGENT_PLIST).new; \
		echo "launchctl kickstart -k $(SERVICE)"; \
		launchctl kickstart -k $(SERVICE); \
	else \
		mv -f $(AGENT_PLIST).new $(AGENT_PLIST); \
		if [ $$registered = 1 ]; then \
			echo "launchctl bootout $(SERVICE)"; \
			launchctl bootout $(SERVICE) || true; \
			i=0; \
			while launchctl print $(SERVICE) >/dev/null 2>&1; do \
				i=$$((i + 1)); \
				if [ $$i -gt 50 ]; then echo "$(SERVICE) still registered after 5s" >&2; exit 1; fi; \
				sleep 0.1; \
			done; \
		fi; \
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
