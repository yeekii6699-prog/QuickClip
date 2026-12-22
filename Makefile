APP := build/QuickClip.app
BIN := $(APP)/Contents/MacOS/QuickClip
FLAGS := -target $(shell uname -m)-apple-macosx26.0 -Osize -warnings-as-errors

.PHONY: all check install benchmark
all: $(BIN)

$(BIN): main.swift History.swift Picker.swift Info.plist QuickClip.icns Makefile
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp QuickClip.icns $(APP)/Contents/Resources/
	plutil -lint Info.plist
	cp Info.plist $(APP)/Contents/
	xcrun swiftc $(FLAGS) History.swift Picker.swift main.swift -o $@
	codesign --force --sign - --timestamp=none $(APP)
	codesign --verify --strict $(APP)

check:
	mkdir -p build
	xcrun swiftc $(FLAGS) History.swift Picker.swift Tests.swift -o build/Tests
	build/Tests

build/MemoryProbe: History.swift Picker.swift MemoryProbe.swift Makefile
	mkdir -p build
	xcrun swiftc $(FLAGS) History.swift Picker.swift MemoryProbe.swift -o $@

benchmark: build/MemoryProbe
	./build/MemoryProbe

install: check all
	mkdir -p "$(HOME)/Applications"
	ditto $(APP) "$(HOME)/Applications/QuickClip.app"
	codesign --verify --strict "$(HOME)/Applications/QuickClip.app"
