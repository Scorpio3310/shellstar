/** A request as the app takes it: from node:http in `serve`, built by hand in the tests. */
export interface RawRequest {
  method: string;
  /** The path and query, as in the request line: `/v1/invoices?status=open`. */
  url: string;
  headers?: Record<string, string | string[] | undefined>;
  body?: string;
}

export interface Request {
  method: string;
  path: string;
  query: URLSearchParams;
  /** Lower-case names, as node:http gives them. */
  headers: Record<string, string>;
  body: string;
  params: Record<string, string>;
  requestId: string;
}

export interface Response {
  status: number;
  /** Lower-case names. */
  headers: Record<string, string>;
  body: string;
}

export type Handler = (request: Request) => Response | Promise<Response>;
