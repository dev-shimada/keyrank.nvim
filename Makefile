NVIM ?= nvim
STYLUA ?= stylua
LUACHECK ?= luacheck

.PHONY: test lint format

test:
	$(NVIM) --headless --noplugin -u tests/minimal_init.lua \
		-c "PlenaryBustedDirectory tests/ { minimal_init = 'tests/minimal_init.lua', sequential = true }"

lint:
	$(STYLUA) --check .
	$(LUACHECK) .

format:
	$(STYLUA) .
