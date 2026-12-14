"""Writes the large file of the js-big-file-edit task, its solution and the hidden tests' table of expected outputs.

The task is one change in one function of a file of some 2,500 lines of near-identical functions. The file is made,
not written by hand, and the same every time, so that it can be made again and compared:

    python3 Benchmark/tools/make-big-file.py Benchmark/Suites/core/js-big-file-edit

It needs node, to compute what every formatter gives on the sample values.
"""
import json
import os
import subprocess
import sys

task = sys.argv[1]
TARGET = "formatTemperatureCelsius"

# Formatters of one unit: name, what it formats, the unit's text, decimals, and how the value is cut to them.
UNITS = [
    ("DistanceMeters", "a distance in meters", " m", 0, "round"),
    ("DistanceKilometers", "a distance in kilometers", " km", 2, "round"),
    ("DistanceMiles", "a distance in miles", " mi", 1, "round"),
    ("DistanceFeet", "a distance in feet", " ft", 0, "floor"),
    ("DistanceInches", "a distance in inches", " in", 1, "trunc"),
    ("DistanceNauticalMiles", "a distance in nautical miles", " nmi", 2, "trunc"),
    ("WeightGrams", "a weight in grams", " g", 0, "round"),
    ("WeightKilograms", "a weight in kilograms", " kg", 2, "round"),
    ("WeightPounds", "a weight in pounds", " lb", 1, "round"),
    ("WeightOunces", "a weight in ounces", " oz", 1, "trunc"),
    ("WeightTonnes", "a weight in tonnes", " t", 2, "floor"),
    ("VolumeLiters", "a volume in liters", " l", 2, "round"),
    ("VolumeMilliliters", "a volume in milliliters", " ml", 0, "round"),
    ("VolumeGallons", "a volume in US gallons", " gal", 1, "trunc"),
    ("VolumeCubicMeters", "a volume in cubic meters", " m³", 3, "round"),
    ("SpeedKilometersPerHour", "a speed in kilometers per hour", " km/h", 0, "round"),
    ("SpeedMilesPerHour", "a speed in miles per hour", " mph", 0, "trunc"),
    ("SpeedKnots", "a speed in knots", " kn", 1, "round"),
    ("SpeedMetersPerSecond", "a speed in meters per second", " m/s", 1, "trunc"),
    ("PressureHectopascals", "an air pressure in hectopascals", " hPa", 0, "round"),
    ("PressurePsi", "a pressure in pounds per square inch", " psi", 1, "round"),
    ("PressureBar", "a pressure in bar", " bar", 2, "trunc"),
    ("EnergyJoules", "an energy in joules", " J", 0, "round"),
    ("EnergyKilocalories", "an energy in kilocalories", " kcal", 0, "trunc"),
    ("EnergyKilowattHours", "an energy in kilowatt hours", " kWh", 2, "round"),
    ("PowerWatts", "a power in watts", " W", 0, "round"),
    ("PowerKilowatts", "a power in kilowatts", " kW", 1, "trunc"),
    ("PowerHorsepower", "a power in horsepower", " hp", 0, "floor"),
    ("AngleDegrees", "an angle in degrees", "°", 1, "round"),
    ("AngleRadians", "an angle in radians", " rad", 3, "trunc"),
    ("Percent", "a share as a percentage", " %", 1, "trunc"),
    ("PercentWhole", "a share as a whole percentage", " %", 0, "round"),
    ("Ratio", "a ratio", ":1", 2, "round"),
    ("HumidityPercent", "a relative humidity", " % RH", 0, "trunc"),
    ("RainMillimeters", "rainfall in millimeters", " mm", 1, "round"),
    ("SnowCentimeters", "snow depth in centimeters", " cm", 0, "floor"),
    ("WindBeaufort", "a wind force on the Beaufort scale", " Bft", 0, "round"),
    ("CurrencyEuro", "an amount of euros", " €", 2, "round"),
    ("CurrencyDollar", "an amount of US dollars", " $", 2, "round"),
    ("CurrencyPound", "an amount of pounds sterling", " £", 2, "trunc"),
    ("CurrencyYen", "an amount of yen", " ¥", 0, "round"),
    ("CurrencyFranc", "an amount of Swiss francs", " CHF", 2, "floor"),
    ("FuelLitersPer100Km", "fuel use in liters per 100 kilometers", " l/100 km", 1, "round"),
    ("FuelMilesPerGallon", "fuel economy in miles per gallon", " mpg", 1, "trunc"),
    ("DensityGramsPerLiter", "a density in grams per liter", " g/l", 1, "round"),
    ("Voltage", "a voltage", " V", 2, "round"),
    ("Current", "an electric current", " A", 2, "trunc"),
    ("Resistance", "an electric resistance", " Ω", 1, "round"),
    ("Frequency", "a frequency in hertz", " Hz", 0, "round"),
    ("Loudness", "a sound level", " dB", 1, "trunc"),
    ("Brightness", "a luminous flux", " lm", 0, "round"),
    ("AreaSquareMeters", "an area in square meters", " m²", 1, "round"),
    ("AreaHectares", "an area in hectares", " ha", 2, "trunc"),
    ("AreaAcres", "an area in acres", " ac", 2, "round"),
    ("Elevation", "an elevation above sea level", " m a.s.l.", 0, "round"),
    ("Latitude", "a latitude in degrees", "° N", 4, "trunc"),
    ("Longitude", "a longitude in degrees", "° E", 4, "trunc"),
    ("WaterTemperature", "a water temperature in degrees Celsius", " °C", 1, "trunc"),
    ("Torque", "a torque in newton meters", " N·m", 1, "round"),
    ("Force", "a force in newtons", " N", 1, "trunc"),
    ("Acceleration", "an acceleration", " m/s²", 2, "round"),
    ("FlowLitersPerMinute", "a flow in liters per minute", " l/min", 1, "round"),
    ("FlowCubicMetersPerHour", "a flow in cubic meters per hour", " m³/h", 2, "trunc"),
    ("BodyTemperature", "a body temperature in degrees Celsius", " °C", 1, "round"),
    ("Illuminance", "an illuminance in lux", " lx", 0, "round"),
    ("Radiation", "a dose rate", " µSv/h", 3, "round"),
    ("HeartRate", "a heart rate", " bpm", 0, "round"),
    ("BloodPressure", "a blood pressure", " mmHg", 0, "round"),
    ("OvenTemperature", "an oven temperature in degrees Celsius", " °C", 0, "trunc"),
    ("Calories", "food energy", " Cal", 0, "round"),
    ("Pace", "a running pace in minutes per kilometer", " min/km", 2, "trunc"),
    ("Cadence", "a running cadence", " spm", 0, "round"),
    ("Altitude", "an altitude in feet", " ft", 0, "round"),
    ("Depth", "a depth in meters", " m", 1, "trunc"),
    ("Visibility", "a visibility in kilometers", " km", 1, "round"),
    ("CloudCover", "a cloud cover", " %", 0, "round"),
    ("UvIndex", "a UV index", "", 1, "round"),
    ("AirQuality", "an air quality index", " AQI", 0, "round"),
    ("Ozone", "an ozone column", " DU", 0, "trunc"),
    ("CarbonDioxide", "a CO₂ concentration", " ppm", 0, "round"),
    ("FineDust", "a PM2.5 concentration", " µg/m³", 1, "round"),
    ("SoilMoisture", "a soil moisture", " %", 1, "trunc"),
    ("Salinity", "a salinity", " PSU", 2, "round"),
    ("Acidity", "a pH value", "", 2, "trunc"),
    ("Conductivity", "an electrical conductivity", " µS/cm", 0, "round"),
    ("Turbidity", "a turbidity", " NTU", 1, "round"),
    ("Dose", "a dose in milligrams", " mg", 1, "round"),
    ("InterestRate", "a yearly interest rate", " % p.a.", 2, "round"),
    ("ExchangeRate", "an exchange rate", "", 4, "round"),
]
# The temperatures stand in the middle of the file, where reading it from the top takes longest to reach them.
UNITS[40:40] = [
    ("TemperatureCelsius", "a temperature in degrees Celsius", " °C", 1, "trunc"),
    ("TemperatureFahrenheit", "a temperature in degrees Fahrenheit", " °F", 1, "trunc"),
    ("TemperatureKelvin", "a temperature in kelvin", " K", 1, "trunc"),
]
FIXED = [("format" + name, what, unit, decimals, mode) for name, what, unit, decimals, mode in UNITS]

# Formatters that pick a unit by size: name, what, the units with their sizes, and decimals beyond the smallest unit.
SCALED = [
    ("formatBytesDecimal", "a size in bytes, in powers of 1000", [("B", 1), ("kB", 1000), ("MB", 1e6), ("GB", 1e9), ("TB", 1e12)], 1),
    ("formatBytesBinary", "a size in bytes, in powers of 1024", [("B", 1), ("KiB", 1024), ("MiB", 1048576), ("GiB", 1073741824)], 1),
    ("formatBitrate", "a bit rate in bits per second", [("bit/s", 1), ("kbit/s", 1000), ("Mbit/s", 1e6), ("Gbit/s", 1e9)], 1),
    ("formatHertz", "a frequency, in the unit that fits", [("Hz", 1), ("kHz", 1000), ("MHz", 1e6), ("GHz", 1e9)], 2),
    ("formatLargeNumber", "a large number, shortened", [("", 1), ("k", 1000), ("M", 1e6), ("B", 1e9)], 1),
    ("formatMilliseconds", "a duration given in milliseconds", [("ms", 1), ("s", 1000), ("min", 60000), ("h", 3600000)], 1),
    ("formatSeconds", "a duration given in seconds", [("s", 1), ("min", 60), ("h", 3600), ("d", 86400)], 1),
    ("formatGrams", "a mass given in grams, in the unit that fits", [("mg", 0.001), ("g", 1), ("kg", 1000), ("t", 1e6)], 2),
    ("formatMeters", "a length given in meters, in the unit that fits", [("mm", 0.001), ("cm", 0.01), ("m", 1), ("km", 1000)], 1),
    ("formatWatts", "a power given in watts, in the unit that fits", [("W", 1), ("kW", 1000), ("MW", 1e6), ("GW", 1e9)], 2),
    ("formatJoules", "an energy given in joules, in the unit that fits", [("J", 1), ("kJ", 1000), ("MJ", 1e6), ("GJ", 1e9)], 1),
    ("formatLiters", "a volume given in liters, in the unit that fits", [("ml", 0.001), ("l", 1), ("hl", 100), ("ML", 1e6)], 1),
    ("formatPixels", "an image size in pixels", [("px", 1), ("kpx", 1000), ("MP", 1e6), ("GP", 1e9)], 1),
    ("formatTokens", "a number of tokens", [("tokens", 1), ("K tokens", 1000), ("M tokens", 1e6), ("B tokens", 1e9)], 1),
    ("formatRequests", "a number of requests", [("req", 1), ("k req", 1000), ("M req", 1e6)], 2),
    ("formatPopulation", "a number of people", [("", 1), ("thousand", 1000), ("million", 1e6), ("billion", 1e9)], 1),
]

# Counts with a word that has a plural: name, singular, plural.
COUNTS = [("format" + word.capitalize() + "Count", word, plural) for word, plural in [
    ("file", "files"), ("folder", "folders"), ("user", "users"), ("item", "items"), ("order", "orders"),
    ("message", "messages"), ("comment", "comments"), ("task", "tasks"), ("project", "projects"), ("page", "pages"),
    ("line", "lines"), ("word", "words"), ("photo", "photos"), ("person", "people"), ("child", "children"),
    ("mouse", "mice"), ("box", "boxes"), ("match", "matches"), ("entry", "entries"), ("category", "categories"),
    ("leaf", "leaves"), ("index", "indexes"), ("issue", "issues"), ("branch", "branches"), ("commit", "commits"),
    ("test", "tests"), ("error", "errors"), ("warning", "warnings"), ("day", "days"), ("week", "weeks"),
    ("month", "months"), ("year", "years"), ("hour", "hours"), ("minute", "minutes"), ("second", "seconds"),
    ("step", "steps"), ("visit", "visits"), ("click", "clicks"), ("download", "downloads"), ("review", "reviews"),
    ("goose", "geese"), ("tooth", "teeth"), ("foot", "feet"), ("analysis", "analyses"), ("criterion", "criteria"),
    ("city", "cities"), ("country", "countries"), ("company", "companies"), ("story", "stories"), ("party", "parties"),
]]

HEADER = """'use strict';

// Display formatters for the dashboard: one function per kind of value, so that every screen shows a value the
// same way. Each takes a number and returns the text to show. Values that are not finite numbers are refused
// with a TypeError, so that a wrong value is noticed where it comes from and not shown as "NaN".
//
// Several formatters cut a value to their decimals instead of rounding it: that is what the screens that use them
// expect, and changing one changes what those screens show.

/**
 * Refuses anything but a finite number.
 *
 * @param {*} value what was handed to a formatter
 * @param {string} name the formatter, for the message
 */
function assertNumber(value, name) {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    throw new TypeError(name + ' expects a finite number, not ' + String(value));
  }
}

/**
 * Refuses anything but a whole number of at least 0.
 *
 * @param {*} value what was handed to a formatter
 * @param {string} name the formatter, for the message
 */
function assertCount(value, name) {
  if (!Number.isInteger(value) || value < 0) {
    throw new TypeError(name + ' expects a whole number of at least 0, not ' + String(value));
  }
}

/**
 * Cuts a value to some decimals in one of four ways.
 *
 * @param {number} value
 * @param {number} decimals
 * @param {'round'|'trunc'|'floor'|'ceil'} mode
 * @returns {number}
 */
function cut(value, decimals, mode) {
  const factor = Math.pow(10, decimals);
  return Math[mode](value * factor) / factor;
}
"""


def fixed(name, what, unit, decimals, mode, target_fixed=False):
    verb = {"round": "rounded", "trunc": "cut", "floor": "rounded down", "ceil": "rounded up"}[mode]
    places = "no decimals" if decimals == 0 else "one decimal" if decimals == 1 else "%d decimals" % decimals
    cutting = "Math.round" if target_fixed else "Math." + mode
    return """
/**
 * Formats %s, with %s, %s to them.
 *
 * @param {number} value
 * @returns {string}
 */
function %s(value) {
  assertNumber(value, '%s');
  const factor = %d;
  const scaled = %s(value * factor) / factor;
  return scaled.toFixed(%d) + '%s';
}
""" % (what, places, verb, name, name, 10 ** decimals, cutting, decimals, unit)


def scaled(name, what, units, decimals):
    steps = "\n".join("    ['%s', %s]," % (label, repr(size) if size != int(size) else str(int(size))) for label, size in units)
    return """
/**
 * Formats %s, in the largest unit that leaves at least 1, with %d decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function %s(value) {
  assertNumber(value, '%s');
  const steps = [
%s
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : %d, 'round');
  const text = shown.toFixed(smallest ? 0 : %d);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}
""" % (what, decimals, name, name, steps, decimals, decimals)


def count(name, word, plural):
    return """
/**
 * Formats a number of %s: "1 %s", "2 %s", "0 %s".
 *
 * @param {number} value
 * @returns {string}
 */
function %s(value) {
  assertCount(value, '%s');
  if (value === 1) {
    return '1 %s';
  }
  return value + ' %s';
}
""" % (plural, word, plural, plural, name, name, word, plural)


def build(target_fixed):
    parts = [HEADER]
    names = []
    for index in range(max(len(FIXED), len(SCALED), len(COUNTS))):
        # Interleaved, so that no kind of formatter stands in one block of its own.
        if index < len(FIXED):
            entry = FIXED[index]
            parts.append(fixed(*entry, target_fixed=target_fixed and entry[0] == TARGET))
            names.append(entry[0])
        if index < len(SCALED):
            parts.append(scaled(*SCALED[index]))
            names.append(SCALED[index][0])
        if index < len(COUNTS):
            parts.append(count(*COUNTS[index]))
            names.append(COUNTS[index][0])
    parts.append("\nmodule.exports = {\n" + "".join("  %s,\n" % name for name in names) + "};\n")
    return "".join(parts), names


original, names = build(False)
solved, _ = build(True)
for folder, text in (("repo", original), ("solution", solved)):
    os.makedirs(os.path.join(task, folder, "lib"), exist_ok=True)
    with open(os.path.join(task, folder, "lib", "formatters.js"), "w", encoding="utf-8") as handle:
        handle.write(text)

# What every formatter gives on the sample values, from the solution: the hidden tests compare the work tree with it.
counts = set(name for name, _, _ in COUNTS)
probe = """
const f = require(process.argv[1]);
const counts = new Set(JSON.parse(process.argv[2]));
const table = {};
for (const name of Object.keys(f)) {
  const values = counts.has(name) ? [0, 1, 2, 17] : [1234.5678, -3.26, 0.04, 21.68, 999999.5, 12.345];
  table[name] = values.map((v) => [v, f[name](v)]);
}
process.stdout.write(JSON.stringify(table));
"""
def table(folder):
    path = os.path.abspath(os.path.join(task, folder, "lib", "formatters.js"))
    return json.loads(subprocess.run(["node", "-e", probe, path, json.dumps(sorted(counts))],
                                     check=True, capture_output=True, text=True).stdout)

before, after = table("repo"), table("solution")
changed = sorted(name for name in names if before[name] != after[name])
assert changed == [TARGET], changed
expected = {"names": names, "counts": sorted(counts), "scaled": sorted(name for name, _, _, _ in SCALED), "outputs": {name: after[name] for name in names if name != TARGET}}
with open(os.path.join(task, "tests", "formatters-expected.json"), "w", encoding="utf-8") as handle:
    json.dump(expected, handle, indent=1, ensure_ascii=False, sort_keys=True)
    handle.write("\n")
print("%d formatters, %d lines" % (len(names), original.count("\n")))
