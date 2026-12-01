# A test that runs Soufflé itself (`@tag :souffle`) holds a fixture's
# saved rows to the Soufflé installed here. Where there is none the
# fixture's rows are still what the reference engine is held to.
exclude = if System.find_executable("souffle"), do: [], else: [:souffle]

ExUnit.start(exclude: exclude)
