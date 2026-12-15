/**
 * Errors the domain raises. The HTTP layer maps each kind to a status and an error code; the CLI prints the
 * message. None of them carries a stack worth showing to a client.
 */

export class NotFoundError extends Error {
  readonly resource: string;
  readonly id: string;
  constructor(resource: string, id: string) {
    super(`No such ${resource}: ${id}`);
    this.name = "NotFoundError";
    this.resource = resource;
    this.id = id;
  }
}

/** Input that breaks a rule. `field` names the offending field, as the client sent it. */
export class ValidationError extends Error {
  readonly field: string | null;
  constructor(message: string, field: string | null = null) {
    super(message);
    this.name = "ValidationError";
    this.field = field;
  }
}

/** A request that is well formed but not allowed in the record's current state. */
export class ConflictError extends Error {
  readonly code: string;
  constructor(code: string, message: string) {
    super(message);
    this.name = "ConflictError";
    this.code = code;
  }
}
