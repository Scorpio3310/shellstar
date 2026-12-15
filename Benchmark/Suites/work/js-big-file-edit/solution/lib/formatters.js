'use strict';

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

/**
 * Formats a distance in meters, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatDistanceMeters(value) {
  assertNumber(value, 'formatDistanceMeters');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' m';
}

/**
 * Formats a size in bytes, in powers of 1000, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatBytesDecimal(value) {
  assertNumber(value, 'formatBytesDecimal');
  const steps = [
    ['B', 1],
    ['kB', 1000],
    ['MB', 1000000],
    ['GB', 1000000000],
    ['TB', 1000000000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of files: "1 file", "2 files", "0 files".
 *
 * @param {number} value
 * @returns {string}
 */
function formatFileCount(value) {
  assertCount(value, 'formatFileCount');
  if (value === 1) {
    return '1 file';
  }
  return value + ' files';
}

/**
 * Formats a distance in kilometers, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatDistanceKilometers(value) {
  assertNumber(value, 'formatDistanceKilometers');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' km';
}

/**
 * Formats a size in bytes, in powers of 1024, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatBytesBinary(value) {
  assertNumber(value, 'formatBytesBinary');
  const steps = [
    ['B', 1],
    ['KiB', 1024],
    ['MiB', 1048576],
    ['GiB', 1073741824],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of folders: "1 folder", "2 folders", "0 folders".
 *
 * @param {number} value
 * @returns {string}
 */
function formatFolderCount(value) {
  assertCount(value, 'formatFolderCount');
  if (value === 1) {
    return '1 folder';
  }
  return value + ' folders';
}

/**
 * Formats a distance in miles, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatDistanceMiles(value) {
  assertNumber(value, 'formatDistanceMiles');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' mi';
}

/**
 * Formats a bit rate in bits per second, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatBitrate(value) {
  assertNumber(value, 'formatBitrate');
  const steps = [
    ['bit/s', 1],
    ['kbit/s', 1000],
    ['Mbit/s', 1000000],
    ['Gbit/s', 1000000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of users: "1 user", "2 users", "0 users".
 *
 * @param {number} value
 * @returns {string}
 */
function formatUserCount(value) {
  assertCount(value, 'formatUserCount');
  if (value === 1) {
    return '1 user';
  }
  return value + ' users';
}

/**
 * Formats a distance in feet, with no decimals, rounded down to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatDistanceFeet(value) {
  assertNumber(value, 'formatDistanceFeet');
  const factor = 1;
  const scaled = Math.floor(value * factor) / factor;
  return scaled.toFixed(0) + ' ft';
}

/**
 * Formats a frequency, in the unit that fits, in the largest unit that leaves at least 1, with 2 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatHertz(value) {
  assertNumber(value, 'formatHertz');
  const steps = [
    ['Hz', 1],
    ['kHz', 1000],
    ['MHz', 1000000],
    ['GHz', 1000000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 2, 'round');
  const text = shown.toFixed(smallest ? 0 : 2);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of items: "1 item", "2 items", "0 items".
 *
 * @param {number} value
 * @returns {string}
 */
function formatItemCount(value) {
  assertCount(value, 'formatItemCount');
  if (value === 1) {
    return '1 item';
  }
  return value + ' items';
}

/**
 * Formats a distance in inches, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatDistanceInches(value) {
  assertNumber(value, 'formatDistanceInches');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' in';
}

/**
 * Formats a large number, shortened, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatLargeNumber(value) {
  assertNumber(value, 'formatLargeNumber');
  const steps = [
    ['', 1],
    ['k', 1000],
    ['M', 1000000],
    ['B', 1000000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of orders: "1 order", "2 orders", "0 orders".
 *
 * @param {number} value
 * @returns {string}
 */
function formatOrderCount(value) {
  assertCount(value, 'formatOrderCount');
  if (value === 1) {
    return '1 order';
  }
  return value + ' orders';
}

/**
 * Formats a distance in nautical miles, with 2 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatDistanceNauticalMiles(value) {
  assertNumber(value, 'formatDistanceNauticalMiles');
  const factor = 100;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(2) + ' nmi';
}

/**
 * Formats a duration given in milliseconds, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatMilliseconds(value) {
  assertNumber(value, 'formatMilliseconds');
  const steps = [
    ['ms', 1],
    ['s', 1000],
    ['min', 60000],
    ['h', 3600000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of messages: "1 message", "2 messages", "0 messages".
 *
 * @param {number} value
 * @returns {string}
 */
function formatMessageCount(value) {
  assertCount(value, 'formatMessageCount');
  if (value === 1) {
    return '1 message';
  }
  return value + ' messages';
}

/**
 * Formats a weight in grams, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatWeightGrams(value) {
  assertNumber(value, 'formatWeightGrams');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' g';
}

/**
 * Formats a duration given in seconds, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatSeconds(value) {
  assertNumber(value, 'formatSeconds');
  const steps = [
    ['s', 1],
    ['min', 60],
    ['h', 3600],
    ['d', 86400],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of comments: "1 comment", "2 comments", "0 comments".
 *
 * @param {number} value
 * @returns {string}
 */
function formatCommentCount(value) {
  assertCount(value, 'formatCommentCount');
  if (value === 1) {
    return '1 comment';
  }
  return value + ' comments';
}

/**
 * Formats a weight in kilograms, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatWeightKilograms(value) {
  assertNumber(value, 'formatWeightKilograms');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' kg';
}

/**
 * Formats a mass given in grams, in the unit that fits, in the largest unit that leaves at least 1, with 2 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatGrams(value) {
  assertNumber(value, 'formatGrams');
  const steps = [
    ['mg', 0.001],
    ['g', 1],
    ['kg', 1000],
    ['t', 1000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 2, 'round');
  const text = shown.toFixed(smallest ? 0 : 2);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of tasks: "1 task", "2 tasks", "0 tasks".
 *
 * @param {number} value
 * @returns {string}
 */
function formatTaskCount(value) {
  assertCount(value, 'formatTaskCount');
  if (value === 1) {
    return '1 task';
  }
  return value + ' tasks';
}

/**
 * Formats a weight in pounds, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatWeightPounds(value) {
  assertNumber(value, 'formatWeightPounds');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' lb';
}

/**
 * Formats a length given in meters, in the unit that fits, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatMeters(value) {
  assertNumber(value, 'formatMeters');
  const steps = [
    ['mm', 0.001],
    ['cm', 0.01],
    ['m', 1],
    ['km', 1000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of projects: "1 project", "2 projects", "0 projects".
 *
 * @param {number} value
 * @returns {string}
 */
function formatProjectCount(value) {
  assertCount(value, 'formatProjectCount');
  if (value === 1) {
    return '1 project';
  }
  return value + ' projects';
}

/**
 * Formats a weight in ounces, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatWeightOunces(value) {
  assertNumber(value, 'formatWeightOunces');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' oz';
}

/**
 * Formats a power given in watts, in the unit that fits, in the largest unit that leaves at least 1, with 2 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatWatts(value) {
  assertNumber(value, 'formatWatts');
  const steps = [
    ['W', 1],
    ['kW', 1000],
    ['MW', 1000000],
    ['GW', 1000000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 2, 'round');
  const text = shown.toFixed(smallest ? 0 : 2);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of pages: "1 page", "2 pages", "0 pages".
 *
 * @param {number} value
 * @returns {string}
 */
function formatPageCount(value) {
  assertCount(value, 'formatPageCount');
  if (value === 1) {
    return '1 page';
  }
  return value + ' pages';
}

/**
 * Formats a weight in tonnes, with 2 decimals, rounded down to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatWeightTonnes(value) {
  assertNumber(value, 'formatWeightTonnes');
  const factor = 100;
  const scaled = Math.floor(value * factor) / factor;
  return scaled.toFixed(2) + ' t';
}

/**
 * Formats an energy given in joules, in the unit that fits, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatJoules(value) {
  assertNumber(value, 'formatJoules');
  const steps = [
    ['J', 1],
    ['kJ', 1000],
    ['MJ', 1000000],
    ['GJ', 1000000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of lines: "1 line", "2 lines", "0 lines".
 *
 * @param {number} value
 * @returns {string}
 */
function formatLineCount(value) {
  assertCount(value, 'formatLineCount');
  if (value === 1) {
    return '1 line';
  }
  return value + ' lines';
}

/**
 * Formats a volume in liters, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatVolumeLiters(value) {
  assertNumber(value, 'formatVolumeLiters');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' l';
}

/**
 * Formats a volume given in liters, in the unit that fits, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatLiters(value) {
  assertNumber(value, 'formatLiters');
  const steps = [
    ['ml', 0.001],
    ['l', 1],
    ['hl', 100],
    ['ML', 1000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of words: "1 word", "2 words", "0 words".
 *
 * @param {number} value
 * @returns {string}
 */
function formatWordCount(value) {
  assertCount(value, 'formatWordCount');
  if (value === 1) {
    return '1 word';
  }
  return value + ' words';
}

/**
 * Formats a volume in milliliters, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatVolumeMilliliters(value) {
  assertNumber(value, 'formatVolumeMilliliters');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' ml';
}

/**
 * Formats an image size in pixels, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPixels(value) {
  assertNumber(value, 'formatPixels');
  const steps = [
    ['px', 1],
    ['kpx', 1000],
    ['MP', 1000000],
    ['GP', 1000000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of photos: "1 photo", "2 photos", "0 photos".
 *
 * @param {number} value
 * @returns {string}
 */
function formatPhotoCount(value) {
  assertCount(value, 'formatPhotoCount');
  if (value === 1) {
    return '1 photo';
  }
  return value + ' photos';
}

/**
 * Formats a volume in US gallons, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatVolumeGallons(value) {
  assertNumber(value, 'formatVolumeGallons');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' gal';
}

/**
 * Formats a number of tokens, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatTokens(value) {
  assertNumber(value, 'formatTokens');
  const steps = [
    ['tokens', 1],
    ['K tokens', 1000],
    ['M tokens', 1000000],
    ['B tokens', 1000000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of people: "1 person", "2 people", "0 people".
 *
 * @param {number} value
 * @returns {string}
 */
function formatPersonCount(value) {
  assertCount(value, 'formatPersonCount');
  if (value === 1) {
    return '1 person';
  }
  return value + ' people';
}

/**
 * Formats a volume in cubic meters, with 3 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatVolumeCubicMeters(value) {
  assertNumber(value, 'formatVolumeCubicMeters');
  const factor = 1000;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(3) + ' m³';
}

/**
 * Formats a number of requests, in the largest unit that leaves at least 1, with 2 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatRequests(value) {
  assertNumber(value, 'formatRequests');
  const steps = [
    ['req', 1],
    ['k req', 1000],
    ['M req', 1000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 2, 'round');
  const text = shown.toFixed(smallest ? 0 : 2);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of children: "1 child", "2 children", "0 children".
 *
 * @param {number} value
 * @returns {string}
 */
function formatChildCount(value) {
  assertCount(value, 'formatChildCount');
  if (value === 1) {
    return '1 child';
  }
  return value + ' children';
}

/**
 * Formats a speed in kilometers per hour, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatSpeedKilometersPerHour(value) {
  assertNumber(value, 'formatSpeedKilometersPerHour');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' km/h';
}

/**
 * Formats a number of people, in the largest unit that leaves at least 1, with 1 decimals beyond the
 * smallest unit, rounded.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPopulation(value) {
  assertNumber(value, 'formatPopulation');
  const steps = [
    ['', 1],
    ['thousand', 1000],
    ['million', 1000000],
    ['billion', 1000000000],
  ];
  let unit = steps[0];
  for (const step of steps) {
    if (Math.abs(value) >= step[1]) {
      unit = step;
    }
  }
  const smallest = unit === steps[0];
  const shown = cut(value / unit[1], smallest ? 0 : 1, 'round');
  const text = shown.toFixed(smallest ? 0 : 1);
  return unit[0] === '' ? text : text + ' ' + unit[0];
}

/**
 * Formats a number of mice: "1 mouse", "2 mice", "0 mice".
 *
 * @param {number} value
 * @returns {string}
 */
function formatMouseCount(value) {
  assertCount(value, 'formatMouseCount');
  if (value === 1) {
    return '1 mouse';
  }
  return value + ' mice';
}

/**
 * Formats a speed in miles per hour, with no decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatSpeedMilesPerHour(value) {
  assertNumber(value, 'formatSpeedMilesPerHour');
  const factor = 1;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(0) + ' mph';
}

/**
 * Formats a number of boxes: "1 box", "2 boxes", "0 boxes".
 *
 * @param {number} value
 * @returns {string}
 */
function formatBoxCount(value) {
  assertCount(value, 'formatBoxCount');
  if (value === 1) {
    return '1 box';
  }
  return value + ' boxes';
}

/**
 * Formats a speed in knots, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatSpeedKnots(value) {
  assertNumber(value, 'formatSpeedKnots');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' kn';
}

/**
 * Formats a number of matches: "1 match", "2 matches", "0 matches".
 *
 * @param {number} value
 * @returns {string}
 */
function formatMatchCount(value) {
  assertCount(value, 'formatMatchCount');
  if (value === 1) {
    return '1 match';
  }
  return value + ' matches';
}

/**
 * Formats a speed in meters per second, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatSpeedMetersPerSecond(value) {
  assertNumber(value, 'formatSpeedMetersPerSecond');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' m/s';
}

/**
 * Formats a number of entries: "1 entry", "2 entries", "0 entries".
 *
 * @param {number} value
 * @returns {string}
 */
function formatEntryCount(value) {
  assertCount(value, 'formatEntryCount');
  if (value === 1) {
    return '1 entry';
  }
  return value + ' entries';
}

/**
 * Formats an air pressure in hectopascals, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPressureHectopascals(value) {
  assertNumber(value, 'formatPressureHectopascals');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' hPa';
}

/**
 * Formats a number of categories: "1 category", "2 categories", "0 categories".
 *
 * @param {number} value
 * @returns {string}
 */
function formatCategoryCount(value) {
  assertCount(value, 'formatCategoryCount');
  if (value === 1) {
    return '1 category';
  }
  return value + ' categories';
}

/**
 * Formats a pressure in pounds per square inch, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPressurePsi(value) {
  assertNumber(value, 'formatPressurePsi');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' psi';
}

/**
 * Formats a number of leaves: "1 leaf", "2 leaves", "0 leaves".
 *
 * @param {number} value
 * @returns {string}
 */
function formatLeafCount(value) {
  assertCount(value, 'formatLeafCount');
  if (value === 1) {
    return '1 leaf';
  }
  return value + ' leaves';
}

/**
 * Formats a pressure in bar, with 2 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPressureBar(value) {
  assertNumber(value, 'formatPressureBar');
  const factor = 100;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(2) + ' bar';
}

/**
 * Formats a number of indexes: "1 index", "2 indexes", "0 indexes".
 *
 * @param {number} value
 * @returns {string}
 */
function formatIndexCount(value) {
  assertCount(value, 'formatIndexCount');
  if (value === 1) {
    return '1 index';
  }
  return value + ' indexes';
}

/**
 * Formats an energy in joules, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatEnergyJoules(value) {
  assertNumber(value, 'formatEnergyJoules');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' J';
}

/**
 * Formats a number of issues: "1 issue", "2 issues", "0 issues".
 *
 * @param {number} value
 * @returns {string}
 */
function formatIssueCount(value) {
  assertCount(value, 'formatIssueCount');
  if (value === 1) {
    return '1 issue';
  }
  return value + ' issues';
}

/**
 * Formats an energy in kilocalories, with no decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatEnergyKilocalories(value) {
  assertNumber(value, 'formatEnergyKilocalories');
  const factor = 1;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(0) + ' kcal';
}

/**
 * Formats a number of branches: "1 branch", "2 branches", "0 branches".
 *
 * @param {number} value
 * @returns {string}
 */
function formatBranchCount(value) {
  assertCount(value, 'formatBranchCount');
  if (value === 1) {
    return '1 branch';
  }
  return value + ' branches';
}

/**
 * Formats an energy in kilowatt hours, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatEnergyKilowattHours(value) {
  assertNumber(value, 'formatEnergyKilowattHours');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' kWh';
}

/**
 * Formats a number of commits: "1 commit", "2 commits", "0 commits".
 *
 * @param {number} value
 * @returns {string}
 */
function formatCommitCount(value) {
  assertCount(value, 'formatCommitCount');
  if (value === 1) {
    return '1 commit';
  }
  return value + ' commits';
}

/**
 * Formats a power in watts, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPowerWatts(value) {
  assertNumber(value, 'formatPowerWatts');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' W';
}

/**
 * Formats a number of tests: "1 test", "2 tests", "0 tests".
 *
 * @param {number} value
 * @returns {string}
 */
function formatTestCount(value) {
  assertCount(value, 'formatTestCount');
  if (value === 1) {
    return '1 test';
  }
  return value + ' tests';
}

/**
 * Formats a power in kilowatts, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPowerKilowatts(value) {
  assertNumber(value, 'formatPowerKilowatts');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' kW';
}

/**
 * Formats a number of errors: "1 error", "2 errors", "0 errors".
 *
 * @param {number} value
 * @returns {string}
 */
function formatErrorCount(value) {
  assertCount(value, 'formatErrorCount');
  if (value === 1) {
    return '1 error';
  }
  return value + ' errors';
}

/**
 * Formats a power in horsepower, with no decimals, rounded down to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPowerHorsepower(value) {
  assertNumber(value, 'formatPowerHorsepower');
  const factor = 1;
  const scaled = Math.floor(value * factor) / factor;
  return scaled.toFixed(0) + ' hp';
}

/**
 * Formats a number of warnings: "1 warning", "2 warnings", "0 warnings".
 *
 * @param {number} value
 * @returns {string}
 */
function formatWarningCount(value) {
  assertCount(value, 'formatWarningCount');
  if (value === 1) {
    return '1 warning';
  }
  return value + ' warnings';
}

/**
 * Formats an angle in degrees, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatAngleDegrees(value) {
  assertNumber(value, 'formatAngleDegrees');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + '°';
}

/**
 * Formats a number of days: "1 day", "2 days", "0 days".
 *
 * @param {number} value
 * @returns {string}
 */
function formatDayCount(value) {
  assertCount(value, 'formatDayCount');
  if (value === 1) {
    return '1 day';
  }
  return value + ' days';
}

/**
 * Formats an angle in radians, with 3 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatAngleRadians(value) {
  assertNumber(value, 'formatAngleRadians');
  const factor = 1000;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(3) + ' rad';
}

/**
 * Formats a number of weeks: "1 week", "2 weeks", "0 weeks".
 *
 * @param {number} value
 * @returns {string}
 */
function formatWeekCount(value) {
  assertCount(value, 'formatWeekCount');
  if (value === 1) {
    return '1 week';
  }
  return value + ' weeks';
}

/**
 * Formats a share as a percentage, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPercent(value) {
  assertNumber(value, 'formatPercent');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' %';
}

/**
 * Formats a number of months: "1 month", "2 months", "0 months".
 *
 * @param {number} value
 * @returns {string}
 */
function formatMonthCount(value) {
  assertCount(value, 'formatMonthCount');
  if (value === 1) {
    return '1 month';
  }
  return value + ' months';
}

/**
 * Formats a share as a whole percentage, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPercentWhole(value) {
  assertNumber(value, 'formatPercentWhole');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' %';
}

/**
 * Formats a number of years: "1 year", "2 years", "0 years".
 *
 * @param {number} value
 * @returns {string}
 */
function formatYearCount(value) {
  assertCount(value, 'formatYearCount');
  if (value === 1) {
    return '1 year';
  }
  return value + ' years';
}

/**
 * Formats a ratio, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatRatio(value) {
  assertNumber(value, 'formatRatio');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ':1';
}

/**
 * Formats a number of hours: "1 hour", "2 hours", "0 hours".
 *
 * @param {number} value
 * @returns {string}
 */
function formatHourCount(value) {
  assertCount(value, 'formatHourCount');
  if (value === 1) {
    return '1 hour';
  }
  return value + ' hours';
}

/**
 * Formats a relative humidity, with no decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatHumidityPercent(value) {
  assertNumber(value, 'formatHumidityPercent');
  const factor = 1;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(0) + ' % RH';
}

/**
 * Formats a number of minutes: "1 minute", "2 minutes", "0 minutes".
 *
 * @param {number} value
 * @returns {string}
 */
function formatMinuteCount(value) {
  assertCount(value, 'formatMinuteCount');
  if (value === 1) {
    return '1 minute';
  }
  return value + ' minutes';
}

/**
 * Formats rainfall in millimeters, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatRainMillimeters(value) {
  assertNumber(value, 'formatRainMillimeters');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' mm';
}

/**
 * Formats a number of seconds: "1 second", "2 seconds", "0 seconds".
 *
 * @param {number} value
 * @returns {string}
 */
function formatSecondCount(value) {
  assertCount(value, 'formatSecondCount');
  if (value === 1) {
    return '1 second';
  }
  return value + ' seconds';
}

/**
 * Formats snow depth in centimeters, with no decimals, rounded down to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatSnowCentimeters(value) {
  assertNumber(value, 'formatSnowCentimeters');
  const factor = 1;
  const scaled = Math.floor(value * factor) / factor;
  return scaled.toFixed(0) + ' cm';
}

/**
 * Formats a number of steps: "1 step", "2 steps", "0 steps".
 *
 * @param {number} value
 * @returns {string}
 */
function formatStepCount(value) {
  assertCount(value, 'formatStepCount');
  if (value === 1) {
    return '1 step';
  }
  return value + ' steps';
}

/**
 * Formats a wind force on the Beaufort scale, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatWindBeaufort(value) {
  assertNumber(value, 'formatWindBeaufort');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' Bft';
}

/**
 * Formats a number of visits: "1 visit", "2 visits", "0 visits".
 *
 * @param {number} value
 * @returns {string}
 */
function formatVisitCount(value) {
  assertCount(value, 'formatVisitCount');
  if (value === 1) {
    return '1 visit';
  }
  return value + ' visits';
}

/**
 * Formats an amount of euros, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCurrencyEuro(value) {
  assertNumber(value, 'formatCurrencyEuro');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' €';
}

/**
 * Formats a number of clicks: "1 click", "2 clicks", "0 clicks".
 *
 * @param {number} value
 * @returns {string}
 */
function formatClickCount(value) {
  assertCount(value, 'formatClickCount');
  if (value === 1) {
    return '1 click';
  }
  return value + ' clicks';
}

/**
 * Formats an amount of US dollars, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCurrencyDollar(value) {
  assertNumber(value, 'formatCurrencyDollar');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' $';
}

/**
 * Formats a number of downloads: "1 download", "2 downloads", "0 downloads".
 *
 * @param {number} value
 * @returns {string}
 */
function formatDownloadCount(value) {
  assertCount(value, 'formatDownloadCount');
  if (value === 1) {
    return '1 download';
  }
  return value + ' downloads';
}

/**
 * Formats an amount of pounds sterling, with 2 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCurrencyPound(value) {
  assertNumber(value, 'formatCurrencyPound');
  const factor = 100;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(2) + ' £';
}

/**
 * Formats a number of reviews: "1 review", "2 reviews", "0 reviews".
 *
 * @param {number} value
 * @returns {string}
 */
function formatReviewCount(value) {
  assertCount(value, 'formatReviewCount');
  if (value === 1) {
    return '1 review';
  }
  return value + ' reviews';
}

/**
 * Formats a temperature in degrees Celsius, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatTemperatureCelsius(value) {
  assertNumber(value, 'formatTemperatureCelsius');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' °C';
}

/**
 * Formats a number of geese: "1 goose", "2 geese", "0 geese".
 *
 * @param {number} value
 * @returns {string}
 */
function formatGooseCount(value) {
  assertCount(value, 'formatGooseCount');
  if (value === 1) {
    return '1 goose';
  }
  return value + ' geese';
}

/**
 * Formats a temperature in degrees Fahrenheit, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatTemperatureFahrenheit(value) {
  assertNumber(value, 'formatTemperatureFahrenheit');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' °F';
}

/**
 * Formats a number of teeth: "1 tooth", "2 teeth", "0 teeth".
 *
 * @param {number} value
 * @returns {string}
 */
function formatToothCount(value) {
  assertCount(value, 'formatToothCount');
  if (value === 1) {
    return '1 tooth';
  }
  return value + ' teeth';
}

/**
 * Formats a temperature in kelvin, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatTemperatureKelvin(value) {
  assertNumber(value, 'formatTemperatureKelvin');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' K';
}

/**
 * Formats a number of feet: "1 foot", "2 feet", "0 feet".
 *
 * @param {number} value
 * @returns {string}
 */
function formatFootCount(value) {
  assertCount(value, 'formatFootCount');
  if (value === 1) {
    return '1 foot';
  }
  return value + ' feet';
}

/**
 * Formats an amount of yen, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCurrencyYen(value) {
  assertNumber(value, 'formatCurrencyYen');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' ¥';
}

/**
 * Formats a number of analyses: "1 analysis", "2 analyses", "0 analyses".
 *
 * @param {number} value
 * @returns {string}
 */
function formatAnalysisCount(value) {
  assertCount(value, 'formatAnalysisCount');
  if (value === 1) {
    return '1 analysis';
  }
  return value + ' analyses';
}

/**
 * Formats an amount of Swiss francs, with 2 decimals, rounded down to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCurrencyFranc(value) {
  assertNumber(value, 'formatCurrencyFranc');
  const factor = 100;
  const scaled = Math.floor(value * factor) / factor;
  return scaled.toFixed(2) + ' CHF';
}

/**
 * Formats a number of criteria: "1 criterion", "2 criteria", "0 criteria".
 *
 * @param {number} value
 * @returns {string}
 */
function formatCriterionCount(value) {
  assertCount(value, 'formatCriterionCount');
  if (value === 1) {
    return '1 criterion';
  }
  return value + ' criteria';
}

/**
 * Formats fuel use in liters per 100 kilometers, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatFuelLitersPer100Km(value) {
  assertNumber(value, 'formatFuelLitersPer100Km');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' l/100 km';
}

/**
 * Formats a number of cities: "1 city", "2 cities", "0 cities".
 *
 * @param {number} value
 * @returns {string}
 */
function formatCityCount(value) {
  assertCount(value, 'formatCityCount');
  if (value === 1) {
    return '1 city';
  }
  return value + ' cities';
}

/**
 * Formats fuel economy in miles per gallon, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatFuelMilesPerGallon(value) {
  assertNumber(value, 'formatFuelMilesPerGallon');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' mpg';
}

/**
 * Formats a number of countries: "1 country", "2 countries", "0 countries".
 *
 * @param {number} value
 * @returns {string}
 */
function formatCountryCount(value) {
  assertCount(value, 'formatCountryCount');
  if (value === 1) {
    return '1 country';
  }
  return value + ' countries';
}

/**
 * Formats a density in grams per liter, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatDensityGramsPerLiter(value) {
  assertNumber(value, 'formatDensityGramsPerLiter');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' g/l';
}

/**
 * Formats a number of companies: "1 company", "2 companies", "0 companies".
 *
 * @param {number} value
 * @returns {string}
 */
function formatCompanyCount(value) {
  assertCount(value, 'formatCompanyCount');
  if (value === 1) {
    return '1 company';
  }
  return value + ' companies';
}

/**
 * Formats a voltage, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatVoltage(value) {
  assertNumber(value, 'formatVoltage');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' V';
}

/**
 * Formats a number of stories: "1 story", "2 stories", "0 stories".
 *
 * @param {number} value
 * @returns {string}
 */
function formatStoryCount(value) {
  assertCount(value, 'formatStoryCount');
  if (value === 1) {
    return '1 story';
  }
  return value + ' stories';
}

/**
 * Formats an electric current, with 2 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCurrent(value) {
  assertNumber(value, 'formatCurrent');
  const factor = 100;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(2) + ' A';
}

/**
 * Formats a number of parties: "1 party", "2 parties", "0 parties".
 *
 * @param {number} value
 * @returns {string}
 */
function formatPartyCount(value) {
  assertCount(value, 'formatPartyCount');
  if (value === 1) {
    return '1 party';
  }
  return value + ' parties';
}

/**
 * Formats an electric resistance, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatResistance(value) {
  assertNumber(value, 'formatResistance');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' Ω';
}

/**
 * Formats a frequency in hertz, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatFrequency(value) {
  assertNumber(value, 'formatFrequency');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' Hz';
}

/**
 * Formats a sound level, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatLoudness(value) {
  assertNumber(value, 'formatLoudness');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' dB';
}

/**
 * Formats a luminous flux, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatBrightness(value) {
  assertNumber(value, 'formatBrightness');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' lm';
}

/**
 * Formats an area in square meters, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatAreaSquareMeters(value) {
  assertNumber(value, 'formatAreaSquareMeters');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' m²';
}

/**
 * Formats an area in hectares, with 2 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatAreaHectares(value) {
  assertNumber(value, 'formatAreaHectares');
  const factor = 100;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(2) + ' ha';
}

/**
 * Formats an area in acres, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatAreaAcres(value) {
  assertNumber(value, 'formatAreaAcres');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' ac';
}

/**
 * Formats an elevation above sea level, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatElevation(value) {
  assertNumber(value, 'formatElevation');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' m a.s.l.';
}

/**
 * Formats a latitude in degrees, with 4 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatLatitude(value) {
  assertNumber(value, 'formatLatitude');
  const factor = 10000;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(4) + '° N';
}

/**
 * Formats a longitude in degrees, with 4 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatLongitude(value) {
  assertNumber(value, 'formatLongitude');
  const factor = 10000;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(4) + '° E';
}

/**
 * Formats a water temperature in degrees Celsius, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatWaterTemperature(value) {
  assertNumber(value, 'formatWaterTemperature');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' °C';
}

/**
 * Formats a torque in newton meters, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatTorque(value) {
  assertNumber(value, 'formatTorque');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' N·m';
}

/**
 * Formats a force in newtons, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatForce(value) {
  assertNumber(value, 'formatForce');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' N';
}

/**
 * Formats an acceleration, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatAcceleration(value) {
  assertNumber(value, 'formatAcceleration');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' m/s²';
}

/**
 * Formats a flow in liters per minute, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatFlowLitersPerMinute(value) {
  assertNumber(value, 'formatFlowLitersPerMinute');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' l/min';
}

/**
 * Formats a flow in cubic meters per hour, with 2 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatFlowCubicMetersPerHour(value) {
  assertNumber(value, 'formatFlowCubicMetersPerHour');
  const factor = 100;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(2) + ' m³/h';
}

/**
 * Formats a body temperature in degrees Celsius, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatBodyTemperature(value) {
  assertNumber(value, 'formatBodyTemperature');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' °C';
}

/**
 * Formats an illuminance in lux, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatIlluminance(value) {
  assertNumber(value, 'formatIlluminance');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' lx';
}

/**
 * Formats a dose rate, with 3 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatRadiation(value) {
  assertNumber(value, 'formatRadiation');
  const factor = 1000;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(3) + ' µSv/h';
}

/**
 * Formats a heart rate, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatHeartRate(value) {
  assertNumber(value, 'formatHeartRate');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' bpm';
}

/**
 * Formats a blood pressure, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatBloodPressure(value) {
  assertNumber(value, 'formatBloodPressure');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' mmHg';
}

/**
 * Formats an oven temperature in degrees Celsius, with no decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatOvenTemperature(value) {
  assertNumber(value, 'formatOvenTemperature');
  const factor = 1;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(0) + ' °C';
}

/**
 * Formats food energy, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCalories(value) {
  assertNumber(value, 'formatCalories');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' Cal';
}

/**
 * Formats a running pace in minutes per kilometer, with 2 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatPace(value) {
  assertNumber(value, 'formatPace');
  const factor = 100;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(2) + ' min/km';
}

/**
 * Formats a running cadence, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCadence(value) {
  assertNumber(value, 'formatCadence');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' spm';
}

/**
 * Formats an altitude in feet, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatAltitude(value) {
  assertNumber(value, 'formatAltitude');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' ft';
}

/**
 * Formats a depth in meters, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatDepth(value) {
  assertNumber(value, 'formatDepth');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' m';
}

/**
 * Formats a visibility in kilometers, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatVisibility(value) {
  assertNumber(value, 'formatVisibility');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' km';
}

/**
 * Formats a cloud cover, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCloudCover(value) {
  assertNumber(value, 'formatCloudCover');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' %';
}

/**
 * Formats a UV index, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatUvIndex(value) {
  assertNumber(value, 'formatUvIndex');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + '';
}

/**
 * Formats an air quality index, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatAirQuality(value) {
  assertNumber(value, 'formatAirQuality');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' AQI';
}

/**
 * Formats an ozone column, with no decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatOzone(value) {
  assertNumber(value, 'formatOzone');
  const factor = 1;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(0) + ' DU';
}

/**
 * Formats a CO₂ concentration, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatCarbonDioxide(value) {
  assertNumber(value, 'formatCarbonDioxide');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' ppm';
}

/**
 * Formats a PM2.5 concentration, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatFineDust(value) {
  assertNumber(value, 'formatFineDust');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' µg/m³';
}

/**
 * Formats a soil moisture, with one decimal, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatSoilMoisture(value) {
  assertNumber(value, 'formatSoilMoisture');
  const factor = 10;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(1) + ' %';
}

/**
 * Formats a salinity, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatSalinity(value) {
  assertNumber(value, 'formatSalinity');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' PSU';
}

/**
 * Formats a pH value, with 2 decimals, cut to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatAcidity(value) {
  assertNumber(value, 'formatAcidity');
  const factor = 100;
  const scaled = Math.trunc(value * factor) / factor;
  return scaled.toFixed(2) + '';
}

/**
 * Formats an electrical conductivity, with no decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatConductivity(value) {
  assertNumber(value, 'formatConductivity');
  const factor = 1;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(0) + ' µS/cm';
}

/**
 * Formats a turbidity, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatTurbidity(value) {
  assertNumber(value, 'formatTurbidity');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' NTU';
}

/**
 * Formats a dose in milligrams, with one decimal, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatDose(value) {
  assertNumber(value, 'formatDose');
  const factor = 10;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(1) + ' mg';
}

/**
 * Formats a yearly interest rate, with 2 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatInterestRate(value) {
  assertNumber(value, 'formatInterestRate');
  const factor = 100;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(2) + ' % p.a.';
}

/**
 * Formats an exchange rate, with 4 decimals, rounded to them.
 *
 * @param {number} value
 * @returns {string}
 */
function formatExchangeRate(value) {
  assertNumber(value, 'formatExchangeRate');
  const factor = 10000;
  const scaled = Math.round(value * factor) / factor;
  return scaled.toFixed(4) + '';
}

module.exports = {
  formatDistanceMeters,
  formatBytesDecimal,
  formatFileCount,
  formatDistanceKilometers,
  formatBytesBinary,
  formatFolderCount,
  formatDistanceMiles,
  formatBitrate,
  formatUserCount,
  formatDistanceFeet,
  formatHertz,
  formatItemCount,
  formatDistanceInches,
  formatLargeNumber,
  formatOrderCount,
  formatDistanceNauticalMiles,
  formatMilliseconds,
  formatMessageCount,
  formatWeightGrams,
  formatSeconds,
  formatCommentCount,
  formatWeightKilograms,
  formatGrams,
  formatTaskCount,
  formatWeightPounds,
  formatMeters,
  formatProjectCount,
  formatWeightOunces,
  formatWatts,
  formatPageCount,
  formatWeightTonnes,
  formatJoules,
  formatLineCount,
  formatVolumeLiters,
  formatLiters,
  formatWordCount,
  formatVolumeMilliliters,
  formatPixels,
  formatPhotoCount,
  formatVolumeGallons,
  formatTokens,
  formatPersonCount,
  formatVolumeCubicMeters,
  formatRequests,
  formatChildCount,
  formatSpeedKilometersPerHour,
  formatPopulation,
  formatMouseCount,
  formatSpeedMilesPerHour,
  formatBoxCount,
  formatSpeedKnots,
  formatMatchCount,
  formatSpeedMetersPerSecond,
  formatEntryCount,
  formatPressureHectopascals,
  formatCategoryCount,
  formatPressurePsi,
  formatLeafCount,
  formatPressureBar,
  formatIndexCount,
  formatEnergyJoules,
  formatIssueCount,
  formatEnergyKilocalories,
  formatBranchCount,
  formatEnergyKilowattHours,
  formatCommitCount,
  formatPowerWatts,
  formatTestCount,
  formatPowerKilowatts,
  formatErrorCount,
  formatPowerHorsepower,
  formatWarningCount,
  formatAngleDegrees,
  formatDayCount,
  formatAngleRadians,
  formatWeekCount,
  formatPercent,
  formatMonthCount,
  formatPercentWhole,
  formatYearCount,
  formatRatio,
  formatHourCount,
  formatHumidityPercent,
  formatMinuteCount,
  formatRainMillimeters,
  formatSecondCount,
  formatSnowCentimeters,
  formatStepCount,
  formatWindBeaufort,
  formatVisitCount,
  formatCurrencyEuro,
  formatClickCount,
  formatCurrencyDollar,
  formatDownloadCount,
  formatCurrencyPound,
  formatReviewCount,
  formatTemperatureCelsius,
  formatGooseCount,
  formatTemperatureFahrenheit,
  formatToothCount,
  formatTemperatureKelvin,
  formatFootCount,
  formatCurrencyYen,
  formatAnalysisCount,
  formatCurrencyFranc,
  formatCriterionCount,
  formatFuelLitersPer100Km,
  formatCityCount,
  formatFuelMilesPerGallon,
  formatCountryCount,
  formatDensityGramsPerLiter,
  formatCompanyCount,
  formatVoltage,
  formatStoryCount,
  formatCurrent,
  formatPartyCount,
  formatResistance,
  formatFrequency,
  formatLoudness,
  formatBrightness,
  formatAreaSquareMeters,
  formatAreaHectares,
  formatAreaAcres,
  formatElevation,
  formatLatitude,
  formatLongitude,
  formatWaterTemperature,
  formatTorque,
  formatForce,
  formatAcceleration,
  formatFlowLitersPerMinute,
  formatFlowCubicMetersPerHour,
  formatBodyTemperature,
  formatIlluminance,
  formatRadiation,
  formatHeartRate,
  formatBloodPressure,
  formatOvenTemperature,
  formatCalories,
  formatPace,
  formatCadence,
  formatAltitude,
  formatDepth,
  formatVisibility,
  formatCloudCover,
  formatUvIndex,
  formatAirQuality,
  formatOzone,
  formatCarbonDioxide,
  formatFineDust,
  formatSoilMoisture,
  formatSalinity,
  formatAcidity,
  formatConductivity,
  formatTurbidity,
  formatDose,
  formatInterestRate,
  formatExchangeRate,
};
