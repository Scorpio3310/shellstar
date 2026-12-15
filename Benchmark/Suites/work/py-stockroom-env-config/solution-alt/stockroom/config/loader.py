"""Reads the settings: the schema's defaults, then the config file, then STOCK_<SECTION>_<KEY> environment
variables, then what the command line says.

Each layer is a mapping from ``section.key`` to text (the defaults are already values). Layers are applied in
order, so a later layer wins; every text value is parsed by its option, and a value an option refuses is a
ConfigError that names where it came from.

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


class Config:
    """Settings, read-only once loaded. ``config["report.limit"]`` or ``config.get("report", "limit")``."""

    def __init__(self, values: Mapping[str, Any], path: Optional[str] = None):
        self._values = dict(values)
        self.path = path
        # Where each value came from ("default", "file", "env" or "--set"), for `config show --sources`.
        self.origins: dict[str, str] = {}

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

    def replace(self, **values: Any) -> "Config":
        """A copy with some settings changed; keyword names use "__" for the dot: store__path="x.db"."""
        changed = dict(self._values)
        for key, value in values.items():
            name = key.replace("__", ".")
            if name not in changed:
                raise KeyError("no such setting: %s" % name)
            changed[name] = value
        return Config(changed, self.path)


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


def environment_layer(environ: Mapping[str, str]) -> list[tuple[str, str, str]]:
    """(variable, setting, text) for every STOCK_ variable. One that names no setting is a ConfigError."""
    layer = []
    for variable in sorted(key for key in environ if key.startswith("STOCK_")):
        option = schema.BY_VARIABLE.get(variable)
        if option is None:
            raise ConfigError("%s: no such setting" % variable)
        layer.append((variable, option.name, environ[variable]))
    return layer


def load(explicit: Optional[str] = None, *, overrides: Optional[Mapping[str, str]] = None,
         environ: Optional[Mapping[str, str]] = None, cwd: Optional[str] = None) -> Config:
    """The settings for one run of the command: the defaults, the file, the environment, the command line."""
    environ = os.environ if environ is None else environ
    cwd = os.getcwd() if cwd is None else cwd
    values = schema.defaults()
    origins = dict.fromkeys(values, "default")
    path = find_file(explicit, environ, cwd)
    # Each step: what it is called in --sources, then (where, setting, text) for each value, and the folder that
    # a relative path in it is relative to (None: the current folder, left to the operating system).
    steps = []
    if path is not None:
        steps.append(("file", [(path, name, text) for name, text in read_file(path).items()], os.path.dirname(path)))
    steps.append(("env", environment_layer(environ), None))
    steps.append(("--set", [("command line", name, text) for name, text in (overrides or {}).items()], None))
    for origin, layer, base in steps:
        for where, name, text in layer:
            _apply(values, {name: text}, where, base)
            origins[name] = origin
    _check(values, path or "defaults")
    config = Config(values, path)
    config.origins = origins
    return config


def defaults() -> Config:
    """The settings when nothing is configured."""
    return Config(schema.defaults(), None)
