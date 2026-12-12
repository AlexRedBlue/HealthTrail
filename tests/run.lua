-- Test runner for Health Trail. Run from the project folder:
--   lua tests/run.lua            all tests
--   lua tests/run.lua target     only tests whose name contains "target"
-- Or use the "Run tests" launch config with the Local Lua Debugger, which
-- stops at breakpoints in HealthTrail.lua and the tests.

package.path = "tests/?.lua;" .. package.path

local mock = require("wow_mock")
local filter = arg and arg[1]

local tests = {}

-- Register a test. fn(t) gets the mock plus assertion helpers on `t`.
local function test(name, fn) tests[#tests + 1] = { name = name, fn = fn } end

local function Fail(msg, level) error(msg, (level or 1) + 1) end

local T = setmetatable({}, { __index = mock })
function T.eq(actual, expected, what)
    if actual ~= expected then
        Fail(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2)
    end
end
function T.ok(cond, what)
    if not cond then Fail((what or "condition") .. " was false", 2) end
end

-- Load every test file in the list below.
for _, file in ipairs({ "test_healthtrail" }) do
    require(file)(test)
end

local passed, failed = 0, 0
for _, tc in ipairs(tests) do
    if not filter or tc.name:find(filter, 1, true) then
        mock.reset()
        local ok, err = xpcall(function() tc.fn(T) end, debug.traceback)
        if ok then
            passed = passed + 1
            io.write("PASS  ", tc.name, "\n")
        else
            failed = failed + 1
            io.write("FAIL  ", tc.name, "\n      ", tostring(err):gsub("\n", "\n      "), "\n")
        end
    end
end

io.write(("\n%d passed, %d failed\n"):format(passed, failed))
if failed > 0 then os.exit(1) end
