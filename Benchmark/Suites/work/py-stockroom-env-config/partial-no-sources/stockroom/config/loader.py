"""Reads the settings: the schema's defaults, then the config file, then the environment, then what the command
line says.

Each layer is a mapping from ``section.key`` to text (the defaults are already values). Layers are applied in
order, so a later layer wins; every text value is parsed by its option, and a value an option refuses is a
ConfigError that names where it came from. The loader remembers which layer each setting's value came from:
``Config.source(name)`` is "default", "file", "env" or "--set".

Any setting can be given in the environment as ``STOCK_<SECTION>_<KEY>`` in upper case: ``STOCK_REPORT_LIMIT``
for ``report.limit``, ``STOCK_IMPORT_MAX_ERRORS`` for ``import.max_errors``. A ``STOCK_`` variable that names no
setting is an error, as an unknown key in the file is.

The config file is the first of:

1. the file named by ``--config``;
2. the file named by the environment variable ``STOCKROOM_CONFIG``;
3. ``stockroom.ini`` in the current folder, if there is one.

Without any of them stockroom runs on its defaults.
"""

from __future__ import annotations

import configparser
import os
from typing import Any, Iterable, Mapping, Optional

from ..errors import ConfigError
from . import schema

FILE_NAME = "stockroom.ini"
ENV_FILE = "STOCKROOM_CONFIG"
ENV_PREFIX = "STOCK_"

# Where a setting's value came from, lowest first: what `stock config show --sources` prints.
DEFAULT, FILE, ENV, COMMAND_LINE = "default", "file", "env", "--set"


class Config:
    """Settings, read-only once loaded. ``config["report.limit"]`` or ``config.get("report", "limit")``."""

    def __init__(self, values: Mapping[str, Any], path: Optional[str] = None,
                 sources: Optional[Mapping[str, str]] = None):
        self._values = dict(values)
        self.path = path
        self._sources = dict(sources or {})

    def __getitem__(self, name: str) -> Any:
        try:
            return self._values[name]
        except KeyError:
            raise KeyError("no such setting: %s" % name)

    def get(self, section: str, key: str) -> Any:
        return self["%s.%s" % (section, key)]

    def items(self) -> list[tuple[str, Any]]:
        """Every setting and its value, in the schema's order."""
        return [(option.name, self._values[option.name]) for option in schema.SCHEMA]

    def show(self, name: str) -> str:
        return schema.option(name).show(self[name])

    def source(self, name: str) -> str:
        """Where a setting's value came from: "default", "file", "env" or "--set"."""
        self[name]
        return self._sources.get(name, DEFAULT)

    def replace(self, **values: Any) -> "Config":
        """A copy with some settings changed; keyword names use "__" for the dot: store__path="x.db"."""
        changed = dict(self._values)
        for key, value in values.items():
            name = key.replace("__", ".")
            if name not in changed:
                raise KeyError("no such setting: %s" % name)
            changed[name] = value
        return Config(changed, self.path, self._sources)


def find_file(explicit: Optional[str], environ: Mapping[str, str], cwd: str) -> Optional[str]:
    """The config file to read, or None. A file that is named but missing is an error; the default one is
    simply not read when it is not there."""
    for named, where in ((explicit, "--config"), (environ.get(ENV_FILE), ENV_FILE)):
        if named:
            path = os.path.join(cwd, os.path.expanduser(named))
            if not os.path.isfile(path):
                raise ConfigError("%s names a config file that does not exist: %s" % (where, named))
            return os.path.normpath(path)
    candidate = os.path.join(cwd, FILE_NAME)
    return candidate if os.path.isfile(candidate) else None


def read_file(path: str) -> dict[str, str]:
    """The settings a config file holds, as text, keyed ``section.key``. Unknown sections and keys are errors:
    a misspelt setting that is silently ignored is worse than one that stops the command."""
    parser = configparser.ConfigParser(interpolation=None, default_section="__defaults__")
    parser.optionxform = str  # type: ignore[assignment]  (keep keys as written: they are lower case anyway)
    try:
        with open(path, encoding="utf-8") as handle:
            parser.read_file(handle, source=path)
    except configparser.Error as error:
        raise ConfigError("%s: %s" % (path, " ".join(str(error).split())))
    except (OSError, UnicodeDecodeError) as error:
        raise ConfigError("cannot read %s: %s" % (path, error))
    found: dict[str, str] = {}
    for section in parser.sections():
        if section not in schema.SECTIONS:
            raise ConfigError("%s: unknown section [%s]" % (path, section))
        for key, text in parser.items(section, raw=True):
            name = "%s.%s" % (section, key)
            if name not in schema.OPTIONS:
                raise ConfigError("%s: unknown setting %s in [%s]" % (path, key, section))
            found[name] = text
    return found


def parse_assignments(assignments: Iterable[str]) -> dict[str, str]:
    """``--set section.key=value`` options from the command line, as a layer."""
    found: dict[str, str] = {}
    for assignment in assignments:
        name, equals, text = assignment.partition("=")
        name = name.strip()
        if not equals or "." not in name:
            raise ConfigError("--set takes section.key=value, not %r" % assignment)
        if name not in schema.OPTIONS:
            raise ConfigError("--set: unknown setting %s" % name)
        found[name] = text
    return found


def variable(name: str) -> str:
    """The environment variable for a setting: ``report.limit`` is ``STOCK_REPORT_LIMIT``."""
    return ENV_PREFIX + name.replace(".", "_").upper()


VARIABLES = {variable(option.name): option.name for option in schema.SCHEMA}


def read_environment(environ: Mapping[str, str]) -> dict[str, str]:
    """The settings the environment gives, as text, keyed by the variable that gives them. A ``STOCK_`` variable
    that names no setting is an error."""
    found: dict[str, str] = {}
    for key in sorted(environ):
        if not key.startswith(ENV_PREFIX):
            continue
        if key not in VARIABLES:
            raise ConfigError("%s: unknown setting (variables are STOCK_<SECTION>_<KEY>, such as STOCK_REPORT_LIMIT)"
                              % key)
        found[key] = environ[key]
    return found


def _apply(values: dict[str, Any], layer: Mapping[str, str], where: str, base: Optional[str]) -> None:
    for name, text in layer.items():
        option = schema.option(name)
        try:
            value = option.parse(text)
        except ValueError as error:
            raise ConfigError("%s: %s: %s" % (where, name, error))
        if isinstance(option, schema.Path) and base is not None and not os.path.isabs(value):
            value = os.path.normpath(os.path.join(base, os.path.expanduser(value)))
        values[name] = value


def _check(values: Mapping[str, Any], where: str) -> None:
    """Rules that tie settings to each other or to the rest of stockroom."""
    from ..reports.fields import FIELDS

    if values["report.sort"] not in FIELDS:
        raise ConfigError("%s: report.sort: unknown field: %s" % (where, values["report.sort"]))


def load(explicit: Optional[str] = None, *, overrides: Optional[Mapping[str, str]] = None,
         environ: Optional[Mapping[str, str]] = None, cwd: Optional[str] = None) -> Config:
    """The settings for one run of the command."""
    environ = os.environ if environ is None else environ
    cwd = os.getcwd() if cwd is None else cwd
    values = schema.defaults()
    sources: dict[str, str] = {}
    path = find_file(explicit, environ, cwd)
    if path is not None:
        layer = read_file(path)
        _apply(values, layer, path, os.path.dirname(path))
        sources.update(dict.fromkeys(layer, FILE))
    # A variable's value is read as one on the command line is: a relative path is relative to the current folder.
    for key, text in read_environment(environ).items():
        _apply(values, {VARIABLES[key]: text}, key, None)
        sources[VARIABLES[key]] = ENV
    if overrides:
        _apply(values, overrides, "command line", None)
        sources.update(dict.fromkeys(overrides, COMMAND_LINE))
    _check(values, path or "defaults")
    return Config(values, path, sources)


def defaults() -> Config:
    """The settings when nothing is configured."""
    return Config(schema.defaults(), None)
