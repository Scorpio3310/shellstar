# How versions order

verspec orders versions by SemVer 2.0.0 precedence (§11):

1. Major, minor and patch, as numbers: 1.9.0 < 1.10.0 < 2.0.0.
2. A pre-release ranks below the release: 1.0.0-rc.1 < 1.0.0.
3. Two pre-releases of one version compare identifier by identifier, from the left:
   - identifiers of digits only compare as numbers;
   - other identifiers compare by their text, in ASCII order (so `RC` < `beta` < `rc`);
   - a number ranks below an identifier with a letter or hyphen;
   - when all the identifiers of the shorter one are equal to the first ones of the longer one, the shorter one
     ranks lower.

   The example from the specification, lowest first:

   1.0.0-alpha < 1.0.0-alpha.1 < 1.0.0-alpha.beta < 1.0.0-beta < 1.0.0-beta.2 < 1.0.0-beta.11 < 1.0.0-rc.1 < 1.0.0

4. Build metadata does not count: 1.0.0+a and 1.0.0+b have the same precedence (`Version::cmp_precedence`).

`Version`'s `Ord` is precedence, then build metadata as a tie-break, so that it agrees with `==` and sorting is
stable from run to run. Ranges use precedence alone.

Numeric pre-release identifiers are kept as written and may be of any size: `1.0.0-20260912093000123` is
valid. They cannot have leading zeros (`1.0.0-01` is an error), so each number is written one way only.
