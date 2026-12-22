.PHONY: test format

test:
	nvim --headless -u NONE -l tests/run.lua

format:
	stylua lua plugin tests
