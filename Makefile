.PHONY: start test bench build clean

start:
	mix run --no-halt

test:
	mix test

bench:
	mix run bench/benchmark.exs

build:
	mix escript.build

clean:
	rm -rf _build deps erl_crash.dump schemaloom priv/demo/*.db priv/demo/.schemaloom_state.json
