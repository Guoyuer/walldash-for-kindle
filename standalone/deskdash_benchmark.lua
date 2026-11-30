local time = require("ui/time")
local Log = require("deskdash_log")

local Bench = {}

-- Samples are always taken (a few clock reads); `write` only controls the per-sample TSV.
-- Bench.finish adds each phase to an in-memory stats table that the dashboard flushes hourly.
function Bench.start(write, kind)
    local now = time.now()
    return { kind = kind, write = write, started = now, last = now, phases = {} }
end

-- Add one value (ms or a count) to stats[key] = { n, sum, max }.
function Bench.add(stats, key, value)
    if not stats then return end
    local s = stats[key]
    if not s then s = { n = 0, sum = 0, max = 0 }; stats[key] = s end
    s.n = s.n + 1
    s.sum = s.sum + value
    if value > s.max then s.max = value end
end

function Bench.mark(sample, phase)
    if not sample then return end
    local now = time.now()
    sample.phases[#sample.phases + 1] = { phase, time.to_ms(now - sample.last) }
    sample.last = now
end

function Bench.finish(sample, stats)
    if not sample then return end
    sample.phases[#sample.phases + 1] = { "total", time.to_ms(time.now() - sample.started) }
    for _, phase in ipairs(sample.phases) do Bench.add(stats, sample.kind .. "." .. phase[1], phase[2]) end
    if not sample.write then return end
    local lines = {}
    local stamp = os.date("!%Y-%m-%dT%H:%M:%SZ")
    for _, phase in ipairs(sample.phases) do
        lines[#lines + 1] = string.format("%s\tdev\t%s\t%s\t%.1f\n", stamp, sample.kind, phase[1], phase[2])
    end
    Log.append("/tmp/deskdash_bench.tsv", 256 * 1024, table.concat(lines))
end

return Bench
