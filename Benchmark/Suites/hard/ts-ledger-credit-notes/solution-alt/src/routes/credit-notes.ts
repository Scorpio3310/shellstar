import { readJson } from "../http/body.ts";
import { optionalParam } from "../http/query.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { parseNewCreditNote } from "../credit-notes/service.ts";
import { serializeCreditNote } from "../serializers/credit-note.ts";
import type { Services } from "../services.ts";

export function creditNoteRoutes(router: Router, services: Services): void {
  const { creditNotes } = services;

  router.get("/v1/credit_notes", (request) => {
    const invoice = optionalParam(request.query, "invoice");
    const notes = invoice === undefined ? creditNotes.repo.all() : creditNotes.forInvoice(invoice);
    return json(200, { data: notes.map(serializeCreditNote) });
  });

  router.post("/v1/credit_notes", (request) =>
    json(201, serializeCreditNote(creditNotes.issue(parseNewCreditNote(readJson(request))))),
  );

  router.post("/v1/credit_notes/:id/void", (request) => json(200, serializeCreditNote(creditNotes.void(request.params.id))));

  router.get("/v1/credit_notes/:id", (request) => json(200, serializeCreditNote(creditNotes.get(request.params.id))));
}
