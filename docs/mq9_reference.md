# MQ-9 Reaper: public reference data

Collected from the three sources the user supplied (2026-11-20). These are the numbers the simulation should be judged against. Where the sources disagree, the variant or date is noted.

**Sources**
- **[GA]** GA-ASI MQ-9A product page: https://www.ga-asi.com/remotely-piloted-aircraft/mq-9a
- **[DS]** GA-ASI "MQ-9 Reaper/Predator B" datasheet, © 2019, Block 5 era: https://www.ga-asi.com/air-force/img/downloads/Predator_B_MQ-9_Reaper_datasheet.pdf
- **[AF]** U.S. Air Force Fact Sheet "MQ-9 Reaper Unmanned Aircraft System", September 2008 (via govinfo): https://www.govinfo.gov/content/pkg/GOVPUB-D301-PURL-LPS98707/pdf/GOVPUB-D301-PURL-LPS98707.pdf

## Airframe and performance

| Item | Value | Source |
|---|---|---|
| Wing span | 66 ft / 20.1 m | DS, AF |
| Length | 36 ft / 11 m | DS, AF |
| Height | 12.5 ft / 3.8 m | AF |
| Engine | Honeywell TPE331-10 (-10GD) turboprop, 900 shp max, digital engine control (DEEC) | DS, AF, GA |
| Empty weight | 4,900 lb / 2,223 kg | AF |
| Max take-off weight | 10,500 lb / 4,760 kg (2008); 11,700 lb / 5,307 kg (2019 datasheet) | AF / DS |
| Fuel | 4,000 lb / 602 gal (2008); 3,800 lb / 1,724 kg (2019) | AF / DS |
| Payload | 850 lb / 386 kg internal; 3,750 lb / 1,700 kg external on **7 hardpoints (6 wing, 1 centreline)** | DS (AF: 3,750 lb total; GA: 3,850 lb incl. 3,000 lb external) |
| Max speed | 240 KTAS | DS, GA |
| Cruise | ~200 kt (230 mph) | AF |
| Ceiling | 50,000 ft (AF, GA); 45,000 ft max altitude (DS) | |
| Endurance | 27 h ISR; 34-35 h with Extended Range kit (wing fuel pods, reinforced gear) | DS, GA |
| Range | 3,200 nm | AF |
| Electrical power | 11.0 kW / 45.0 kVA, redundant (Block 5) | DS |

## Systems and features

- **Crew:** pilot and sensor operator in a remote ground control station (GCS). [AF]
- **Datalinks:** C-band line-of-sight data link control; Ku-band beyond line-of-sight / SATCOM data link control. [DS]
- **Flight controls:** triple-redundant flight control system, redundant control surfaces, fault-tolerant; "remotely piloted or fully autonomous". [DS, GA]
- **Avionics:** triple-redundant avionics architecture. [GA]
- **Stores management:** MIL-STD-1760 system; seven external stations. [DS]
- **Pilot's nose camera:** a colour camera generally used by the pilot for flight control. [AF]
- **Deployment:** C-130 transportable or self-deploying; operates from standard airfields; over 90 % operational availability. [DS, AF]

## Sensors (payloads)

- **MTS-B EO/IR turret:** [DS, AF]
  - infrared sensor;
  - colour/monochrome daylight TV;
  - image-intensified TV;
  - each video viewable separately or **fused with the IR**;
  - laser rangefinder/designator for laser-guided munitions.
- **Lynx multi-mode radar:** synthetic aperture radar, which "will enable JDAM targeting" [AF, DS]. Also a multi-mode maritime radar. [DS, GA]
- **Other:** AIS (Automated Identification System), SIGINT/ESM, communications relay. [DS, GA]

## Weapons

- **Missiles:** AGM-114 Hellfire. [DS, AF]
- **Laser-guided bomb:** GBU-12 Paveway II. [DS, AF]
- **GPS-guided bomb:** GBU-38 JDAM. [DS, AF]
- **Laser + GPS bomb:** GBU-49 laser-JDAM. [DS]
- **Mission:** "persistent hunter-killer against emerging targets"; alternate mission ISR. [AF]

## Simulation vs. sources

Point performance at mid-mission mass (3,573 kg: empty + 450 kg payload + half fuel), from `FlightModel.level_performance()`; checked in `tests/flight_tests.gd`.

| Item | Before retune | After retune (2026-11-20) | Sources |
|---|---|---|---|
| Max level TAS, full power | 227 kt FL250, 223 kt FL150 | 242 kt FL250, 232 kt FL150 (flown: 242 kt) | 240 KTAS |
| Service ceiling (100 fpm) | ~41,500 ft | ~47,000 ft | 45,000-50,000 ft |
| ISR endurance, FL250, 1,800 kg | 25.7 h (70 kg/h) | 26.8 h (67 kg/h at 92 KIAS) | 27 h |
| Masses | empty 2,223, fuel 1,800, payload 450 kg | unchanged | 2,223 / 1,724-1,814 / 386 kg |
| External stores | none | 7 stations, carriage only (sim/stores.gd) | 1,700 kg on 7 stations |

Changed parameters (all tuned estimates, not engine or wind-tunnel data): cd0 0.025 -> 0.024, Oswald factor 0.80 -> 0.85, power lapse exponent 0.7 -> 0.55 (the TPE331-10 is flat-rated).

The 27 h figure is presumably with an ISR-only load. With stores the drag and weight rise and both endurance and ceiling must drop: that is the stores-management step.

### With stores (2026-11-20, sim/stores.gd)

Fuel loaded to the 5,307 kg MTOW limit, performance at half that fuel, FL250. Store masses are approx. public figures (not in the three sources); drag areas are estimates.

| Loadout | Stores | Max TAS | Ceiling | Endurance | Source figure |
|---|---|---|---|---|---|
| clean | 0 kg | 242 kt | 47,000 ft | 26.8 h (1,800 kg) | 27 h ISR |
| hf4 (4 Hellfire) | 256 kg | 228 kt | 43,000 ft | 23.1 h | none |
| hunter (+2 GBU-12) | 716 kg | 216 kt | 38,500 ft | 18.9 h | none in these sources |
| jdam (+2 GBU-38) | 762 kg | 217 kt | 38,500 ft | 18.8 h | none |
| er_isr (2 ER pods) | 140 kg + 680 kg fuel | 226 kt | 41,500 ft | 29.5 h (2,480 kg) | 34-35 h with ER kit |
| er (+4 Hellfire) | 396 kg | 215 kt | 39,000 ft | 24.1 h (2,238 kg) | none |

Gap: the ER figure is ~5 h short. Within the 2019 MTOW and our 450 kg internal payload (published: 386 kg), there's not enough fuel mass for 34 h at this drag. The published number presumably assumes a lighter, slower profile.

### Sensor channels in the sim (2026-11-20)

| Source item [DS, AF] | In the sim |
|---|---|
| Infrared sensor | IR channel: heat model + thermal render, white/black hot, AGC, noise, NUC (sim/thermal_model.gd, ui/gcs/sensor_video.gd) |
| Colour/monochrome daylight TV | DTV mono (default) or colour |
| Image-intensified TV | LLTV: exposure-gain intensifier with photon noise |
| Each video fused with the IR | FUSE: IR blended on DTV, adjustable weight |
| Laser rangefinder/designator | LRF (existing) + designator: PRF code, duty limit, spot on the HUD (no weapon uses it yet) |
| Pilot's colour nose camera | Behind the PFD's attitude indicator, 15 fps |

Detector size, NETD, duty limits and intensifier gains are estimates; the sources give none.
