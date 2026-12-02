# Paperwhite 4 battery and suspend experiments

**November 30, 2026**

Keep the existing minute refresh cadence and the stock `mem` suspend path. The standalone dashboard averaged **4.11 mA** over a short battery run, and a separate two-point test estimated the deep-sleep floor at **about 3.1 mA**. The hardware changes tested here showed no repeatable reduction in that floor. The largest measured software candidate was the per-cycle driver trace, which needs another comparison through the real clock refresh path.

## Test setup

- One Wi-Fi Kindle Paperwhite 4 running Amazon firmware 5.18.1 and the 4.1.15-lab126 kernel. The normal dashboard run used the standalone WallDash build.
- Measurements were taken on battery. Isolated suspend trials used the SoC RTC for wake and left the display static, with the conditions listed below. Each pair compares the same device.
- The BD71827 fuel gauge measures whole-device charge at approximately 69,800 counts per mAh. Average battery current is the drop in counts divided by that factor and by elapsed hours. Kernel wall timestamps and the monotonic clock separate suspended time from awake time when both are available.
- Most tests were short and conducted near 26–28 °C battery temperature. Results show the direction and scale for this device and are insufficient to establish a long-run battery life or small per-rail effects.

## Dashboard battery use

| Runtime | Elapsed | Gauge drop | Successful wakes | Average battery current |
| --- | ---: | ---: | ---: | ---: |
| Earlier KOReader-based dashboard | 719 s | 62,744 counts | 11 | 4.50 mA |
| Standalone WallDash | 661 s | 52,714 counts | 10 | 4.11 mA |

The standalone sample recorded 6.52 seconds awake across ten wakes, or about 0.65 seconds per wake. The component timings put the display wait at about 0.26 seconds. Suspend entry and wake took a similar share. Relative to the separate 3.1 mA sleep estimate, the short standalone sample implies roughly 100 mA on average while awake. That is a derived average across two tests, with no measurement of the instantaneous peak. The single sequential runtime comparison does not establish the savings over a full discharge.

Keep minute updates during the regular display schedule. The tested build already used partial DU updates for the clock digits and combined scheduled weather work with a normal minute wake. Its existing 02:00–05:00 night schedule used ten-minute updates.

## Sleep-mode and hardware comparisons

| Trial | Observation | Decision |
| --- | --- | --- |
| `mem` against `standby` | Three roughly 50-second samples per mode averaged 3.64 mA for `mem` and 9.85 mA for `standby`, including entry and wake. | Keep `mem`. |
| BD71827 OUT32K on versus off | The additional charge from the shorter to the longer cycle was 1,508 counts with OUT32K on and 1,624 with it off. Using kernel-timed sleep of about 20 and 45 seconds for the on pair and 21 and 46 seconds for the off pair gives slopes of about 3.11 and 3.33 mA, respectively. Each slope uses two cycles and assumes the same entry and wake cost within the pair. | Keep the stock clock output. |
| Stock SDIO pulls versus disabled pulls | Across four 42-second windows, stock pulls averaged about 5.12 mA and disabled pulls about 7.77 mA. Wi-Fi and Bluetooth were off and the pad registers were read back. | Keep the pulls enabled. |
| SDIO 47 kΩ versus 100 kΩ | Four `mem` cycles in 47/100/100/47 order, with about 26.2 seconds actually asleep per cycle. Wi-Fi and Bluetooth hardware enables read low before and after each cycle. Five command/data pad registers read back as programmed. The 100 kΩ setting drew 1.19 mA more in one pair and 0.05 mA less in the other. These are whole-device averages including entry and wake. | Keep 47 kΩ. A small benefit below the trial's variability remains unresolved. |

The stock `powerd` retest accepted a 120-second client alarm, but the device resumed by power button after about three minutes. The hibernate trial reached `disk` and returned after manual intervention. The settings UI became unresponsive during a subsequent attempt to use Wi-Fi. Restarting the wireless service restored connectivity. These trials did not establish reliable timed recovery. The tests did not identify the root cause of the earlier watchdog reset.

## Driver tracing cost

Sixteen `mem` cycles were grouped in four blocks in off/on/on/off order. Each block made four RTC wakes with the same requested sleep interval, and each cycle wrote a begin and return marker. The test ran on battery with Wi-Fi off, touch locked, and the display static. The trace-on cycles recorded 204 callback timing lines per cycle. All sixteen wakes succeeded.

| Driver callback tracing | Wake cycles | Mean awake time per cycle |
| --- | ---: | ---: |
| Off | 8 | 327 ms |
| On | 8 | 294 ms |

After correcting unequal sleep durations using the 3.1 mA floor estimate, the two paired charge differences were **+4.65 and +1.51 µAh per wake** with tracing enabled. Their mean, **3.08 µAh**, would add approximately **0.16 mA** averaged over the tested schedule of 21 hours with minute wakes and three hours with ten-minute wakes. The short trial showed no increase in elapsed awake time. Its charge estimate comes from two pairs with a static screen and needs replication with real minute updates.

Keep the existing diagnostics while investigating unexplained watchdogs. A future policy that limits detailed callback tracing to diagnostic periods should preserve the begin and return markers. Its trade-off is that a sporadic reset outside those periods can lose the last driver callback.

## DDR and board power domains

- Read-only MMDC and memory-map checks identified 512 MiB of single-rank LPDDR3. The stock `mem` path waits for DDR self-refresh before setting the DDR pads to their low-power state. All seven complete minute-wake sequences recoverable in the sampled standalone kernel log showed the SoC M/F mix being powered down.
- NXP measured 3.13 mW for the DDR and DDR I/O together on its i.MX 6SLL evaluation board in deep sleep. The Kindle uses a different board. A Micron 4 Gb part's typical curves at 20 °C imply about 0.26 mW less DRAM power for half-array self-refresh, about 0.06 mA at a 4.2 V battery before regulator losses. The fitted memory part was not identified, and the stock kernel has no exposed control for safely reserving or offlining the memory that would stop being refreshed. [NXP reference board measurements](https://www.nxp.com/docs/en/application-note/AN12001.pdf#page=4) · [Micron LPDDR3 data sheet](https://pf.unikeyic.com/datasheet/20/d4/b535/20/aa0f3aaf4d1c174d503f4f8fd529288f.pdf#page=19)
- The ARM and SoC sleep presets read back as 0.9 V, matching the inputs in NXP’s documented deep-sleep conditions. USB wake was disabled, and the SoC RTC was enabled for timed wake. [NXP low-power supply conditions](https://www.nxp.com/docs/en/data-sheet/IMX6SLLCEC.pdf#page=22)
- LDO1 and LDO2 were both set to 3.2 V and declared always on by the board configuration. The launch-era Amazon source already disabled an experimental LDO1 voltage drop in the suspend callback and explicitly kept the nominal 3.3 V rail. No public board-level source verified the actual loads on LDO1 or LDO2. The board photos showed neither the net assignments nor individual currents. The PMIC's software-visible telemetry measures whole-device charge, so the contribution of either rail remains unmeasured. [Amazon source release](https://kindledownloads.s3.amazonaws.com/Kindle_src_5.10.1.2_3360340004.tar.gz) · [FCC board photos](https://fccid.io/m/5a0dda77d2ce39e1b7b69e6b4f66bb1b3d1e156836c7410599fbdf1087e17d71.pdf#page=5)

## Follow-up

Validate the logging cost through ordinary minute refreshes before changing the diagnostic policy. A controlled DU/A2 trial could measure energy per clock update and inspect ghosting without changing update frequency. No A2 comparison or CPU frequency-cap test was completed in this investigation. A board-level measurement or a verified schematic would be needed to justify testing LDO2 itself.

The device returned to WallDash with battery mode enabled, stock pad values restored, and the temporary awake flag cleared. These experiments produced no deployed power-policy change.

## Local evidence

Raw captures and the device recovery archives remain outside Git. The table lists the local capture names for matching the summarized measurements.

| Topic | Capture under `tools/inbox/` |
| --- | --- |
| Standalone and previous runtime samples | `standalone-comparison/battery-ab-short-device.tar.gz` |
| `mem` and `standby` | `pw4-suspend-ab-20261130.tsv` |
| OUT32K | `walldash-out32k-repeat-20261130-183725.log` |
| SDIO pulled versus floating | `walldash-sdio-pull-verified-20261130-184510.log` |
| SDIO 47 kΩ versus 100 kΩ | `walldash-sdio-strength-20261130-1924.log` |
| Driver tracing | `walldash-trace-cost-20261130-1917.log` |
| DDR and power domains | `pw4-ddr-power-domains-20261130.log` |
| Stock sleep and hibernate recovery | `pw4-powerd-retest-20261130/` and `pw4-hibernate-probe-02-20261130/` |
