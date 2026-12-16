/* webview-bridge IIFE bundle (global: WebViewBridge). Generated from webview-bridge sources; protocol v1, client 0.1.1.
   Built with Node v22.23.2 type stripping + scope hoisting. Do not edit. */
var WebViewBridge = (function () {
"use strict";

// ---- protocol/constants.ts ----
/**
 * Current supported protocol version.
 */
const PROTOCOL_VERSION = 1;

/**
 * Client JavaScript library version.
 */
const CLIENT_VERSION = "0.1.1";

/**
 * Default bridge registration name on window.
 */
const DEFAULT_BRIDGE_NAME = "NativeBridge";

/**
 * Protocol path namespace separator.
 * Used for protocol-level paths (e.g. "systemBars:hideStatusBar").
 */
const PATH_SEPARATOR = ":";

/**
 * Member names the root bridge proxy reserves for its own utilities (`bridge.toString()`,
 * `bridge.toJSON()`, `bridge.onEvent(name, handler)`, `bridge.dispose()`). A native root member
 * (or namespace) with one of these names is unreachable from JS. The Kotlin JSBridge compiler
 * rejects them; other natives (iOS, hand-written) must avoid them. Nested members may use them.
 */
const RESERVED_ROOT_NAMES                      = new Set([
  "toString",
  "toJSON",
  "onEvent",
  "dispose",
]);

/**
 * Protocol message types.
 */
const MESSAGE_TYPES = {
  REQUEST: "request",
  REPLY: "reply",
  ACK: "ack",
  EVENT: "event",
}         ;

/**
 * Protocol operations.
 */
const OPERATIONS = {
  INIT: "init",
  INVOKE: "invoke",
  GET: "get",
  SET: "set",
}         ;

/**
 * Protocol reply statuses.
 */
const REPLY_STATUS = {
  SUCCESS: "success",
  ACK: "ack",
  ERROR: "error",
}         ;

// ---- protocol/codec.ts ----
                                                                         
             
              
                
              
                
              
                      

/**
 * @zod-candidate This manual structural type guard can be replaced with a Zod schema in zero-dependency-free environments.
 * Validates if an unknown value is a JSON-safe BridgeValue.
 * Disallows undefined, functions, symbols, BigInt, Date, Map, Set, class instances.
 */
function isBridgeValue(val         )                     {
  if (
    val === null ||
    typeof val === "boolean" ||
    typeof val === "number" ||
    typeof val === "string"
  ) {
    return true;
  }
  if (typeof val !== "object") {
    return false;
  }
  const proto = Object.getPrototypeOf(val);
  if (Array.isArray(val)) {
    return val.every(isBridgeValue);
  }
  if (proto !== null && proto !== Object.prototype) {
    return false;
  }
  return Object.values(val                           ).every(isBridgeValue);
}

/**
 * @zod-candidate Can be replaced with Zod schema validation.
 * Validates if an unknown value matches the BridgeReply interface.
 */
function isBridgeReply(val         )                     {
  if (val === null || typeof val !== "object") {
    return false;
  }
  const obj = val                           ;
  const type = obj["type"];
  if (type !== MESSAGE_TYPES.REPLY && type !== MESSAGE_TYPES.ACK) {
    return false;
  }
  if (typeof obj["id"] !== "string" || obj["id"] === "") {
    return false;
  }
  const status = obj["status"];
  if (
    status !== REPLY_STATUS.SUCCESS &&
    status !== REPLY_STATUS.ACK &&
    status !== REPLY_STATUS.ERROR
  ) {
    return false;
  }
  const op = obj["operation"];
  if (
    op !== OPERATIONS.INIT &&
    op !== OPERATIONS.INVOKE &&
    op !== OPERATIONS.GET &&
    op !== OPERATIONS.SET
  ) {
    return false;
  }
  return true;
}

/**
 * @zod-candidate Can be replaced with Zod schema validation.
 * Validates if an unknown value matches the BridgeEvent interface.
 */
function isBridgeEvent(val         )                     {
  if (val === null || typeof val !== "object") {
    return false;
  }
  const obj = val                           ;
  if (obj["type"] !== MESSAGE_TYPES.EVENT) {
    return false;
  }
  if (typeof obj["name"] !== "string" || obj["name"] === "") {
    return false;
  }
  // `payload` may be omitted (native serializers may drop a null payload); it is then delivered as `null`.
  if ("payload" in obj && !isBridgeValue(obj["payload"])) {
    return false;
  }
  return true;
}

/**
 * @zod-candidate Can be replaced with Zod schema validation.
 * Validates if an unknown value matches any BridgeRequest structure.
 */
function isBridgeRequest(val         )                       {
  if (val === null || typeof val !== "object") {
    return false;
  }
  const obj = val                           ;
  if (obj["type"] !== MESSAGE_TYPES.REQUEST) {
    return false;
  }
  if (typeof obj["id"] !== "string" || obj["id"] === "") {
    return false;
  }
  const op = obj["operation"];
  if (
    op !== OPERATIONS.INIT &&
    op !== OPERATIONS.INVOKE &&
    op !== OPERATIONS.GET &&
    op !== OPERATIONS.SET
  ) {
    return false;
  }
  if (typeof obj["payload"] !== "object" || obj["payload"] === null) {
    return false;
  }
  return true;
}

/**
 * @zod-candidate Can be replaced with Zod discriminated union schema (z.discriminatedUnion('type', [...])).
 * Validates if an unknown value matches any BridgeMessage structure.
 */
function isBridgeMessage(val         )                       {
  if (val === null || typeof val !== "object") {
    return false;
  }
  const obj = val                           ;
  const type = obj["type"];
  if (type === MESSAGE_TYPES.REPLY || type === MESSAGE_TYPES.ACK) {
    return isBridgeReply(val);
  }
  if (type === MESSAGE_TYPES.EVENT) {
    return isBridgeEvent(val);
  }
  if (type === MESSAGE_TYPES.REQUEST) {
    return isBridgeRequest(val);
  }
  return false;
}

/**
 * Converts an outbound argument/property value into a JSON-safe BridgeValue, following
 * `JSON.stringify` semantics where they are lossless and throwing where they would silently
 * corrupt data or throw a raw TypeError:
 *
 * - `undefined` becomes `null` in arrays and is omitted in objects (as JSON does);
 * - `Date` becomes its ISO-8601 string; other values with `toJSON()` use its result;
 * - class instances are sent as their own enumerable properties (as JSON does);
 * - `NaN`/`Infinity`, `BigInt`, functions, symbols, `Map`/`Set`/`WeakMap`/`WeakSet`,
 *   binary buffers, Promises and circular references throw an `Error` naming the location.
 *
 * Never mutates the input.
 */
function normalizeBridgeValue(
  value         ,
  location         = "value",
)              {
  return normalizeValue(value, location, new Set        ());
}

function normalizeValue(
  value         ,
  location        ,
  ancestors             ,
)              {
  if (value === null || value === undefined) {
    return null;
  }
  switch (typeof value) {
    case "string":
    case "boolean":
      return value;
    case "number":
      if (!Number.isFinite(value)) {
        throw new Error(
          `${location} is ${String(value)}, which cannot be represented in JSON.`,
        );
      }
      return value;
    case "bigint":
      throw new Error(
        `${location} is a BigInt, which is not supported by the bridge protocol. Convert it to a string or number.`,
      );
    case "function":
    case "symbol":
      throw new Error(
        `${location} is a ${typeof value}, which cannot be sent to native.`,
      );
  }

  const obj = value          ;
  if (obj instanceof Date) {
    if (Number.isNaN(obj.getTime())) {
      throw new Error(`${location} is an invalid Date.`);
    }
    return obj.toISOString();
  }
  if (
    obj instanceof Map ||
    obj instanceof Set ||
    obj instanceof WeakMap ||
    obj instanceof WeakSet ||
    obj instanceof Promise ||
    obj instanceof ArrayBuffer ||
    ArrayBuffer.isView(obj)
  ) {
    throw new Error(
      `${location} is a ${obj.constructor?.name ?? "non-plain object"}, which would be sent as "{}". Convert it to an array or plain object.`,
    );
  }
  if (ancestors.has(obj)) {
    throw new Error(`${location} contains a circular reference.`);
  }

  const toJSON = (obj                        ).toJSON;
  if (typeof toJSON === "function") {
    return normalizeValue(
      (toJSON                            ).call(obj, ""),
      location,
      ancestors,
    );
  }

  ancestors.add(obj);
  try {
    if (Array.isArray(obj)) {
      return obj.map((item, index) =>
        normalizeValue(item, `${location}[${index}]`, ancestors),
      );
    }
    const result                                 = {};
    for (const key of Object.keys(obj)) {
      const item = (obj                           )[key];
      if (item === undefined) {
        continue; // JSON omits undefined properties
      }
      result[key] = normalizeValue(item, `${location}.${key}`, ancestors);
    }
    return result;
  } finally {
    ancestors.delete(obj);
  }
}

/**
 * Encodes a BridgeMessage object into a JSON string.
 */
function encodeBridgeMessage(message               )         {
  return JSON.stringify(message);
}

/**
 * Decodes a raw string message into a validated BridgeMessage object.
 * Returns `null` if the message is malformed or invalid JSON. Never throws.
 */
function decodeBridgeMessage(rawMessage        )                       {
  if (typeof rawMessage !== "string" || rawMessage.trim() === "") {
    return null;
  }
  try {
    const parsed          = JSON.parse(rawMessage);
    if (isBridgeMessage(parsed)) {
      return parsed;
    }
    return null;
  } catch {
    // Malformed JSON is safely caught and ignored at protocol boundary
    return null;
  }
}

// ---- transport/errors.ts ----
                                                          

/**
 * Abstract base class for all bridge-related errors.
 */
class BridgeError extends Error {
                  code        ;

  constructor(message        , code         = "BRIDGE_ERROR") {
    super(message);
    // Default: the class name, so subclasses outside this library keep their own name. Library
    // classes then set a literal `name` (only when constructed as exactly that class), because
    // `constructor.name` is mangled by minifiers (e.g. "he" instead of "BridgeTimeoutError").
    this.name = this.constructor.name;
    this.code = code;
    Object.setPrototypeOf(this, new.target.prototype);
  }
}

/**
 * Error thrown when bridge initialization fails or is rejected.
 */
class BridgeInitializationError extends BridgeError {
  constructor(message        , code         = "INIT_ERROR") {
    super(message, code);
    if (new.target === BridgeInitializationError) this.name = "BridgeInitializationError";
  }
}

/**
 * Error thrown when the underlying transport or native endpoint fails, disappears, or throws.
 */
class BridgeTransportError extends BridgeError {
  constructor(message        , code         = "TRANSPORT_ERROR") {
    super(message, code);
    if (new.target === BridgeTransportError) this.name = "BridgeTransportError";
  }
}

/**
 * Error thrown when a pending request exceeds its configured timeout duration.
 */
class BridgeTimeoutError extends BridgeError {
                  requestId        ;

  constructor(requestId        , timeoutMs        ) {
    super(
      `Bridge request "${requestId}" timed out after ${timeoutMs}ms`,
      "TIMEOUT_ERROR",
    );
    if (new.target === BridgeTimeoutError) this.name = "BridgeTimeoutError";
    this.requestId = requestId;
  }
}

/**
 * Error thrown when protocol validation or payload structure checks fail.
 */
class BridgeProtocolError extends BridgeError {
  constructor(message        , code         = "PROTOCOL_ERROR") {
    super(message, code);
    if (new.target === BridgeProtocolError) this.name = "BridgeProtocolError";
  }
}

/**
 * Error thrown when a native platform operation returns an error status or exception.
 */
class BridgeNativeError extends BridgeError {
                  details              ;

  constructor(
    message        ,
    code         = "NATIVE_ERROR",
    details              ,
  ) {
    super(message, code);
    if (new.target === BridgeNativeError) this.name = "BridgeNativeError";
    this.details = details;
  }
}

/**
 * Error thrown when a lower-level direct transport operation targets an unsupported path or member.
 */
class BridgeUnsupportedError extends BridgeError {
                  path        ;

  constructor(path        , message         , code         = "UNSUPPORTED_ERROR") {
    super(
      message ??
        `Native capability "${path}" is unsupported on the current platform`,
      code,
    );
    if (new.target === BridgeUnsupportedError) this.name = "BridgeUnsupportedError";
    this.path = path;
  }
}

/**
 * Error thrown when writing a property that native exposes as read-only.
 * Extends `BridgeUnsupportedError` so existing `instanceof` checks keep working.
 */
class BridgeReadOnlyError extends BridgeUnsupportedError {
  constructor(path        ) {
    super(path, `Property "${path}" is read-only on native.`, "READ_ONLY_PROPERTY");
    if (new.target === BridgeReadOnlyError) this.name = "BridgeReadOnlyError";
  }
}

// ---- transport/native-transport.ts ----
                                                             
        
                      
                      
                
                
                       
                              
        
                 
             
                
                   
               
                                  
             
              
                    
                    
                        
              
                
              
                                
        
              
                            
                    
                      
                     
                       
                     
             
                     
                  
                         
                      

/**
 * Default timeout for invoke/get/set requests when no `defaultTimeoutMs` is configured.
 * Pass `defaultTimeoutMs: 0` to disable timeouts (e.g. for long-running native operations).
 */
const DEFAULT_REQUEST_TIMEOUT_MS = 30000;

/**
 * Timeout for the initialization handshake when no explicit `defaultTimeoutMs` is configured.
 */
const DEFAULT_INIT_TIMEOUT_MS = 10000;

/**
 * Internal pending request tracker entry.
 */
                          
                                    
                                       
                                        
 

/**
 * Robust RFC4122 v4 UUID generator with standard crypto.randomUUID and fallback mechanism.
 */
function generateUUID()         {
  if (
    typeof crypto !== "undefined" &&
    typeof crypto.randomUUID === "function"
  ) {
    try {
      return crypto.randomUUID();
    } catch {
      // Fallback if crypto.randomUUID is restricted in certain WebViews
    }
  }

  // Fallback UUID v4 generator using Math.random
  return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const v = c === "x" ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

/**
 * Default implementation of NativeTransport protocol driver.
 */
class DefaultNativeTransport                            {
                  endpoint                ;
                   options                                  ;

                   pendingRequests = new Map                        ();
                   eventSubscribers = new Map 
           
                           
   ();

          endpointUnsubscribe                      = null;
          metadataPayload                               = null;
                   explicitTimeoutMs                    ;
          activeSessionId                = null;
          disposed = false;

  constructor(endpoint                , options                         ) {
    this.endpoint = endpoint;
    this.explicitTimeoutMs = options?.defaultTimeoutMs;
    this.options = {
      defaultTimeoutMs: options?.defaultTimeoutMs ?? DEFAULT_REQUEST_TIMEOUT_MS,
    };
    this.attachEndpointListener();
  }

         get endpointName()         {
    return this.endpoint.name;
  }

         get metadata()                               {
    return this.metadataPayload;
  }

         get isInitialized()          {
    return this.metadataPayload !== null;
  }

         get sessionId()                {
    return this.activeSessionId;
  }

         get isDisposed()          {
    return this.disposed;
  }

         async initialize()                                 {
    if (this.disposed) {
      throw new BridgeTransportError(
        `Transport for endpoint "${this.endpoint.name}" is disposed.`,
      );
    }

    if (this.metadataPayload) {
      return this.metadataPayload;
    }

    const initTimeout =
      this.explicitTimeoutMs !== undefined && this.explicitTimeoutMs > 0
        ? this.explicitTimeoutMs
        : DEFAULT_INIT_TIMEOUT_MS;
    const jsSessionId = generateUUID();

    try {
      const replyPayload = await this.sendRequest                       (
        OPERATIONS.INIT,
        undefined,
        {
          bridgeName: this.endpoint.name,
          clientVersion: CLIENT_VERSION,
          sessionId: jsSessionId,
        },
        initTimeout,
      );

      if (!replyPayload || typeof replyPayload !== "object") {
        throw new BridgeInitializationError(
          `Initialization reply payload for endpoint "${this.endpoint.name}" is invalid or null.`,
        );
      }

      const metadataPayload = replyPayload                         ;

      if (
        !metadataPayload.protocolVersion ||
        metadataPayload.protocolVersion !== PROTOCOL_VERSION
      ) {
        throw new BridgeInitializationError(
          `Incompatible bridge protocol version: native reported version ${metadataPayload.protocolVersion}, expected ${PROTOCOL_VERSION}.`,
        );
      }

      // Use native's returned sessionId if available, otherwise fall back to JS-generated sessionId
      const finalSessionId =
        metadataPayload.sessionId && metadataPayload.sessionId.trim() !== ""
          ? metadataPayload.sessionId
          : jsSessionId;

      const normalizedMetadata                        = {
        ...metadataPayload,
        sessionId: finalSessionId,
      };

      if (!Array.isArray(normalizedMetadata.capabilities)) {
        throw new BridgeInitializationError(
          `Initialization reply for endpoint "${this.endpoint.name}" has no capabilities array.`,
        );
      }

      this.metadataPayload = normalizedMetadata;
      this.activeSessionId = finalSessionId;
      return normalizedMetadata;
    } catch (err) {
      if (err instanceof BridgeError) {
        throw err;
      }
      throw new BridgeInitializationError(
        `Failed to initialize bridge transport for endpoint "${this.endpoint.name}": ${
          err instanceof Error ? err.message : String(err)
        }`,
      );
    }
  }

         async invoke                                     (
    path        ,
    args                ,
    timeoutMs         ,
  )             {
    const wireArgs = this.normalizeOutbound(
      () => (args ?? []).map((arg, i) => normalizeBridgeValue(arg, `argument ${i}`)),
      path,
    );
    return this.sendRequest   (OPERATIONS.INVOKE, path, wireArgs, timeoutMs);
  }

         async get                                     (
    path        ,
    timeoutMs         ,
  )             {
    return this.sendRequest   (OPERATIONS.GET, path, undefined, timeoutMs);
  }

         async set(
    path        ,
    value             ,
    timeoutMs         ,
  )                {
    const wireValue = this.normalizeOutbound(
      () => normalizeBridgeValue(value, "value"),
      path,
    );
    await this.sendRequest      (OPERATIONS.SET, path, wireValue, timeoutMs);
  }

  /**
   * Validates outbound values before they are serialized, turning lossy or unserializable values
   * into a `BridgeProtocolError` instead of silent data loss or a raw `TypeError`.
   */
          normalizeOutbound   (convert         , path        )    {
    try {
      return convert();
    } catch (err) {
      throw new BridgeProtocolError(
        `Invalid outbound value for "${path}": ${err instanceof Error ? err.message : String(err)}`,
      );
    }
  }

         onEvent                 (
    eventName        ,
    handler                       ,
  )             {
    if (this.disposed) {
      return () => {};
    }

    let subscribers = this.eventSubscribers.get(eventName);
    if (!subscribers) {
      subscribers = new Set();
      this.eventSubscribers.set(eventName, subscribers);
    }

    const genericHandler = handler                                 ;
    subscribers.add(genericHandler);

    return () => {
      const set = this.eventSubscribers.get(eventName);
      if (set) {
        set.delete(genericHandler);
        if (set.size === 0) {
          this.eventSubscribers.delete(eventName);
        }
      }
    };
  }

          async sendRequest   (
    operation                                   ,
    path         ,
    payloadOrValueOrArgs          ,
    overrideTimeoutMs         ,
  )             {
    if (this.disposed) {
      throw new BridgeTransportError(
        `Transport for endpoint "${this.endpoint.name}" is disposed.`,
      );
    }

    const id = generateUUID();
    const request = this.buildRequestObject(
      operation,
      id,
      path,
      payloadOrValueOrArgs,
    );
    const rawMessage = encodeBridgeMessage(request);

    const timeoutMs = overrideTimeoutMs ?? this.options.defaultTimeoutMs;

    return new Promise   ((resolve, reject) => {
      let timer                                           ;

      if (timeoutMs > 0) {
        timer = setTimeout(() => {
          this.pendingRequests.delete(id);
          reject(new BridgeTimeoutError(id, timeoutMs));
        }, timeoutMs);
      }

      this.pendingRequests.set(id, {
        resolve: (val         ) => {
          if (timer) clearTimeout(timer);
          resolve(val     );
        },
        reject: (err             ) => {
          if (timer) clearTimeout(timer);
          reject(err);
        },
        timer,
      });

      try {
        this.endpoint.postMessage(rawMessage);
      } catch (err) {
        this.pendingRequests.delete(id);
        if (timer) clearTimeout(timer);
        reject(
          new BridgeTransportError(
            `Failed to transmit message over endpoint "${this.endpoint.name}": ${
              err instanceof Error ? err.message : String(err)
            }`,
          ),
        );
      }
    });
  }

          buildRequestObject(
    operation                                   ,
    id        ,
    path         ,
    payloadOrValueOrArgs          ,
  )                {
    if (operation === OPERATIONS.INIT) {
      const payloadObj = payloadOrValueOrArgs                     ;
      const initReq                    = {
        type: MESSAGE_TYPES.REQUEST,
        operation: OPERATIONS.INIT,
        id,
        protocolVersion: PROTOCOL_VERSION,
        payload: {
          bridgeName: payloadObj.bridgeName,
          clientVersion: payloadObj.clientVersion,
          sessionId: payloadObj.sessionId,
        },
      };
      return initReq;
    }

    if (operation === OPERATIONS.INVOKE) {
      return {
        type: MESSAGE_TYPES.REQUEST,
        operation: OPERATIONS.INVOKE,
        id,
        payload: {
          path: path ?? "",
          args: (payloadOrValueOrArgs                 ) ?? [],
          sessionId: this.activeSessionId ?? undefined,
        },
      };
    }

    if (operation === OPERATIONS.GET) {
      return {
        type: MESSAGE_TYPES.REQUEST,
        operation: OPERATIONS.GET,
        id,
        payload: {
          path: path ?? "",
          sessionId: this.activeSessionId ?? undefined,
        },
      };
    }

    // set operation
    return {
      type: MESSAGE_TYPES.REQUEST,
      operation: OPERATIONS.SET,
      id,
      payload: {
        path: path ?? "",
        value: payloadOrValueOrArgs               ,
        sessionId: this.activeSessionId ?? undefined,
      },
    };
  }

          attachEndpointListener()       {
    this.endpointUnsubscribe = this.endpoint.onMessage((rawMessage        ) => {
      this.handleIncomingRawMessage(rawMessage);
    });
  }

          handleIncomingRawMessage(rawMessage        )       {
    if (this.disposed) {
      return;
    }

    const decoded = decodeBridgeMessage(rawMessage);
    if (!decoded) {
      // Ignore invalid or unparseable JSON silently
      return;
    }

    if (isBridgeReply(decoded)) {
      this.processReply(decoded);
    } else if (isBridgeEvent(decoded)) {
      this.processEvent(decoded);
    }
  }

          processReply(reply             )       {
    const pending = this.pendingRequests.get(reply.id);
    if (!pending) {
      return;
    }

    this.pendingRequests.delete(reply.id);

    if (reply.status === REPLY_STATUS.ERROR || reply.error) {
      const errorPayload = reply.error ?? {
        code: "NATIVE_ERROR",
        message: "Native reported error status without payload.",
      };
      pending.reject(
        new BridgeNativeError(
          errorPayload.message,
          errorPayload.code,
          errorPayload.details,
        ),
      );
    } else if (
      reply.type === MESSAGE_TYPES.ACK ||
      reply.status === REPLY_STATUS.ACK ||
      (reply.status === REPLY_STATUS.SUCCESS && reply.result === undefined)
    ) {
      // Void return type resolves cleanly to undefined (void in JS/TS)
      pending.resolve(undefined);
    } else {
      // Explicit value return type (including null, string, number, object, array, boolean)
      pending.resolve(reply.result);
    }
  }

          processEvent(event             )       {
    const subscribers = this.eventSubscribers.get(event.name);
    if (!subscribers || subscribers.size === 0) {
      return;
    }

    const payload = event.payload === undefined ? null : event.payload;
    for (const handler of Array.from(subscribers)) {
      try {
        handler(payload);
      } catch (error) {
        // Isolate subscriber errors from each other, but never hide them.
        if (
          typeof console !== "undefined" &&
          typeof console.error === "function"
        ) {
          console.error(
            `Unhandled exception in native event handler for "${event.name}":`,
            error,
          );
        }
      }
    }
  }

         dispose()       {
    if (this.disposed) {
      return;
    }
    this.disposed = true;

    if (this.endpointUnsubscribe) {
      this.endpointUnsubscribe();
      this.endpointUnsubscribe = null;
    }

    for (const pending of this.pendingRequests.values()) {
      if (pending.timer) clearTimeout(pending.timer);
      pending.reject(
        new BridgeTransportError(
          `Native transport for endpoint "${this.endpoint.name}" was disposed.`,
        ),
      );
    }

    this.pendingRequests.clear();
    this.eventSubscribers.clear();
    this.metadataPayload = null;
    this.activeSessionId = null;

    // Clean up underlying endpoint (removes window message listeners and callback properties)
    this.endpoint.dispose();
  }
}

// ---- endpoint/utils.ts ----
/**
 * Safely inspect properties on the global `window` object without `any`.
 */
function getGlobalWindowProperty   (
  propertyName        ,
)                {
  if (typeof window === "undefined") {
    return undefined;
  }
  const windowRecord = window                                      ;
  const prop = windowRecord[propertyName];
  return prop                 ;
}

/**
 * Safely inspect nested object properties on `window` (e.g. "webkit.messageHandlers").
 */
function getNestedGlobalProperty   (
  path                   ,
)                {
  if (typeof window === "undefined") {
    return undefined;
  }
  let current          = window;
  for (const segment of path) {
    if (current === null || typeof current !== "object") {
      return undefined;
    }
    current = (current                           )[segment];
  }
  return current                 ;
}

/**
 * Sanitize an endpoint name into an injective JavaScript identifier suffix.
 * Encodes non-alphanumeric characters using their hex character code to prevent collision.
 */
function sanitizeIdentifier(name        )         {
  return name.replace(
    /[^a-zA-Z0-9_$]/g,
    (ch) => `_${ch.charCodeAt(0).toString(16)}_`,
  );
}

/**
 * Dispatches an event payload string to a Set of message handlers safely.
 * Isolates subscriber exceptions so one failing handler never prevents others
 * from receiving the message.
 */
function safelyDispatchHandlers(
  handlers                                ,
  message        ,
)       {
  const handlerSnapshot = Array.from(handlers);
  for (const handler of handlerSnapshot) {
    try {
      handler(message);
    } catch (error) {
      // Isolate handler failure from breaking remaining dispatches
      if (
        typeof console !== "undefined" &&
        typeof console.error === "function"
      ) {
        console.error(
          "Unhandled exception in NativeEndpoint message handler:",
          error,
        );
      }
    }
  }
}

// ---- endpoint/android.ts ----
             
                                  
                 
                       
                   
                      
                                                                             

/**
 * Android Modern Endpoint using AndroidX WebKit `addWebMessageListener`.
 * Receives messages via `window[name].onmessage` or `addEventListener('message')`.
 * Sends messages via `window[name].postMessage(message)`.
 */
class AndroidModernEndpoint                           {
                  name        ;
                  platform = "android-modern"         ;

                   listeners = new Set                      ();
          targetObject                                         = null;
          boundEventListener                                             = null;
          installedOnMessage                                             = null;
          previousOnMessage 
                                                           = undefined;
          isDisposed = false;

  constructor(name        ) {
    this.name = name;
    this.initialize();
  }

  /**
   * Static detector: checks if Android Modern `addWebMessageListener` is available
   * for the given endpoint name on `window`.
   * Android Modern objects feature an `onmessage` property or `addEventListener` function.
   */
         static isAvailable(name        )          {
    const obj = getGlobalWindowProperty                                 (name);
    if (!obj || typeof obj.postMessage !== "function") {
      return false;
    }
    // Android Modern WebMessageListener provides onmessage property or addEventListener
    return "onmessage" in obj || typeof obj.addEventListener === "function";
  }

          initialize()       {
    const obj = getGlobalWindowProperty                                 (
      this.name,
    );
    if (!obj || typeof obj.postMessage !== "function") {
      throw new Error(
        `Android Modern WebMessageListener "${this.name}" is not available on window.`,
      );
    }

    this.targetObject = obj;

    // Create the message receiver callback
    this.boundEventListener = (event                  ) => {
      if (this.isDisposed) {
        return;
      }
      let rawData        ;
      if (typeof event.data === "string") {
        rawData = event.data;
      } else if (event.data !== null && event.data !== undefined) {
        rawData = String(event.data);
      } else {
        return;
      }
      safelyDispatchHandlers(this.listeners, rawData);
    };

    // Attach via addEventListener if available, otherwise set onmessage wrapper safely
    if (typeof obj.addEventListener === "function") {
      obj.addEventListener("message", this.boundEventListener);
    } else {
      const existingOnMessage = obj.onmessage;
      this.previousOnMessage = existingOnMessage ?? null;
      this.installedOnMessage = (event                  ) => {
        if (typeof existingOnMessage === "function") {
          try {
            existingOnMessage(event);
          } catch {
            // Isolate existing handler
          }
        }
        if (this.boundEventListener) {
          this.boundEventListener(event);
        }
      };
      obj.onmessage = this.installedOnMessage;
    }
  }

         postMessage(message        )       {
    if (this.isDisposed || !this.targetObject) {
      throw new Error(
        `Android Modern endpoint "${this.name}" is disposed or unavailable.`,
      );
    }
    try {
      this.targetObject.postMessage(message);
    } catch (error) {
      throw new Error(
        `Failed to post message on Android Modern endpoint "${this.name}": ${
          error instanceof Error ? error.message : String(error)
        }`,
      );
    }
  }

         onMessage(handler                      )             {
    if (this.isDisposed) {
      return () => {};
    }
    this.listeners.add(handler);
    return () => {
      this.listeners.delete(handler);
    };
  }

         dispose()       {
    if (this.isDisposed) {
      return;
    }
    this.isDisposed = true;

    if (this.targetObject) {
      if (
        this.boundEventListener &&
        typeof this.targetObject.removeEventListener === "function"
      ) {
        this.targetObject.removeEventListener(
          "message",
          this.boundEventListener,
        );
      } else if (
        this.installedOnMessage &&
        this.targetObject.onmessage === this.installedOnMessage
      ) {
        this.targetObject.onmessage = this.previousOnMessage ?? null;
      }
    }

    this.listeners.clear();
    this.targetObject = null;
    this.boundEventListener = null;
    this.installedOnMessage = null;
    this.previousOnMessage = undefined;
  }
}

// ---- endpoint/android.legacy.ts ----
             
                                   
                 
                       
                      
        
                          
                         
                     
                    

/**
 * Global window receiver interface for legacy native-to-JS callbacks.
 */
                                                           

/**
 * Android Legacy Endpoint using WebView `addJavascriptInterface`.
 *
 * Supports both:
 * 1. Synchronous string return values from native `@JavascriptInterface fun postMessage(rawJson: String): String?`
 * 2. Asynchronous native dispatches to `window.__<sanitizedName>_legacy_receive__(message)`
 */
class AndroidLegacyEndpoint                           {
                  name        ;
                  platform = "android-legacy"         ;

                   listeners = new Set                      ();
          targetObject                                          = null;
                   callbackName        ;
          installedReceiver                                = null;
          isDisposed = false;

  constructor(name        ) {
    this.name = name;
    this.callbackName = `__${sanitizeIdentifier(name)}_legacy_receive__`;
    this.initialize();
  }

  /**
   * Static detector: checks if Android Legacy `addJavascriptInterface` object is available on `window`.
   */
         static isAvailable(name        )          {
    const obj = getGlobalWindowProperty                                  (name);
    if (!obj || typeof obj.postMessage !== "function") {
      return false;
    }
    // Android Legacy interface does NOT have addEventListener or onmessage properties
    return (
      !("onmessage" in obj) &&
      typeof (obj                                      ).addEventListener !==
        "function"
    );
  }

          initialize()       {
    const obj = getGlobalWindowProperty                                  (
      this.name,
    );
    if (!obj || typeof obj.postMessage !== "function") {
      throw new Error(
        `Android Legacy interface "${this.name}" is not available on window.`,
      );
    }

    this.targetObject = obj;

    // Install scoped global receiver on window so native evaluateJavascript can invoke it for async dispatches
    if (typeof window !== "undefined") {
      const windowRecord = window                                      ;

      const receiver                         = (rawMessage        ) => {
        if (this.isDisposed) {
          return;
        }
        if (typeof rawMessage === "string") {
          safelyDispatchHandlers(this.listeners, rawMessage);
        }
      };

      windowRecord[this.callbackName] = receiver;
      this.installedReceiver = receiver;
    }
  }

         postMessage(message        )       {
    if (this.isDisposed || !this.targetObject) {
      throw new Error(
        `Android Legacy endpoint "${this.name}" is disposed or unavailable.`,
      );
    }

    try {
      // Execute postMessage call on injected Android JavascriptInterface object
      const result = this.targetObject.postMessage(message);

      // Handle synchronous return string from native @JavascriptInterface method
      if (result !== undefined && result !== null) {
        const replyString =
          typeof result === "string" ? result : String(result);
        if (replyString.trim() !== "") {
          safelyDispatchHandlers(this.listeners, replyString);
        }
      }
    } catch (error) {
      throw new Error(
        `Failed to post message on Android Legacy endpoint "${this.name}": ${
          error instanceof Error ? error.message : String(error)
        }`,
      );
    }
  }

         onMessage(handler                      )             {
    if (this.isDisposed) {
      return () => {};
    }
    this.listeners.add(handler);
    return () => {
      this.listeners.delete(handler);
    };
  }

         dispose()       {
    if (this.isDisposed) {
      return;
    }
    this.isDisposed = true;

    // Remove legacy callback from window, unless a newer endpoint with the same name replaced it
    if (typeof window !== "undefined") {
      const windowRecord = window                                      ;
      if (windowRecord[this.callbackName] === this.installedReceiver) {
        delete windowRecord[this.callbackName];
      }
    }
    this.installedReceiver = null;

    this.listeners.clear();
    this.targetObject = null;
  }
}

// ---- endpoint/ios.ts ----
             
                 
                       
                               
                      
        
                          
                         
                     
                    

/**
 * iOS Endpoint using WebKit message handlers (`window.webkit.messageHandlers[name]`).
 * Handles both `WKScriptMessageHandlerWithReply` (Promise return values) and unsolicited native
 * messages dispatched to `window.__<sanitizedName>_ios_receive__(message)`.
 */
class IOSEndpoint                           {
                  name        ;
                  platform = "ios"         ;

                   listeners = new Set                      ();
          targetHandler                                      = null;
                   callbackName        ;
          installedReceiver                                         = null;
          isDisposed = false;

  constructor(name        ) {
    this.name = name;
    this.callbackName = `__${sanitizeIdentifier(name)}_ios_receive__`;
    this.initialize();
  }

  /**
   * Static detector: checks if iOS WebKit message handler object is available on `window.webkit.messageHandlers[name]`.
   */
         static isAvailable(name        )          {
    const handler = getNestedGlobalProperty                              ([
      "webkit",
      "messageHandlers",
      name,
    ]);
    if (!handler || typeof handler.postMessage !== "function") {
      return false;
    }
    return true;
  }

          initialize()       {
    const handler = getNestedGlobalProperty                              ([
      "webkit",
      "messageHandlers",
      this.name,
    ]);
    if (!handler || typeof handler.postMessage !== "function") {
      throw new Error(
        `iOS WebKit message handler "${this.name}" is not available.`,
      );
    }

    this.targetHandler = handler;

    // Install scoped global receiver on window for native events / standard handlers
    if (typeof window !== "undefined") {
      const windowRecord = window                                      ;
      const receiver = (rawMessage         ) => {
        if (this.isDisposed || rawMessage === undefined || rawMessage === null) {
          return;
        }
        // Same normalization as the reply path: an object literal passed by native is JSON-encoded
        // instead of becoming "[object Object]".
        const stringMessage =
          typeof rawMessage === "string"
            ? rawMessage
            : JSON.stringify(rawMessage);
        if (typeof stringMessage === "string") {
          safelyDispatchHandlers(this.listeners, stringMessage);
        }
      };
      windowRecord[this.callbackName] = receiver;
      this.installedReceiver = receiver;
    }
  }

         postMessage(message        )       {
    if (this.isDisposed || !this.targetHandler) {
      throw new Error(
        `iOS WebKit endpoint "${this.name}" is disposed or unavailable.`,
      );
    }

    try {
      const result = this.targetHandler.postMessage(message);

      // Handle WKScriptMessageHandlerWithReply Promise return value
      if (
        result !== null &&
        typeof result === "object" &&
        typeof (result                    ).then === "function"
      ) {
        (result                    )
          .then((replyPayload         ) => {
            if (this.isDisposed) {
              return;
            }
            if (replyPayload !== undefined && replyPayload !== null) {
              const replyString =
                typeof replyPayload === "string"
                  ? replyPayload
                  : JSON.stringify(replyPayload);
              if (typeof replyString === "string") {
                safelyDispatchHandlers(this.listeners, replyString);
              }
            }
          })
          .catch((error         ) => {
            if (this.isDisposed) {
              return;
            }
            if (
              typeof console !== "undefined" &&
              typeof console.error === "function"
            ) {
              console.error(
                `iOS WebKit reply handler rejected for endpoint "${this.name}".`,
              );
            }

            // Extract request id from message payload to reject pending invoke immediately
            try {
              const parsed = JSON.parse(message);
              if (parsed && typeof parsed.id === "string") {
                const errorMsg =
                  error instanceof Error
                    ? error.message
                    : String(error || "iOS native handler rejected");
                const syntheticErrorReply = JSON.stringify({
                  type: "reply",
                  operation: parsed.operation || "invoke",
                  id: parsed.id,
                  status: "error",
                  error: {
                    code: "NATIVE_ERROR",
                    message: `iOS WebKit reply handler rejected: ${errorMsg}`,
                  },
                });
                safelyDispatchHandlers(this.listeners, syntheticErrorReply);
              }
            } catch {
              // Ignore if outbound request string is malformed
            }
          });
      }
    } catch (error) {
      throw new Error(
        `Failed to post message on iOS WebKit endpoint "${this.name}": ${
          error instanceof Error ? error.message : String(error)
        }`,
      );
    }
  }

         onMessage(handler                      )             {
    if (this.isDisposed) {
      return () => {};
    }
    this.listeners.add(handler);
    return () => {
      this.listeners.delete(handler);
    };
  }

         dispose()       {
    if (this.isDisposed) {
      return;
    }
    this.isDisposed = true;

    // Clean up window receiver callback, unless a newer endpoint with the same name replaced it
    if (typeof window !== "undefined") {
      const windowRecord = window                                      ;
      if (windowRecord[this.callbackName] === this.installedReceiver) {
        delete windowRecord[this.callbackName];
      }
    }
    this.installedReceiver = null;

    this.listeners.clear();
    this.targetHandler = null;
  }
}

// ---- endpoint/native-endpoint.ts ----
                                                               
                                                     
                                                            
                                       
                                                   

/**
 * Endpoint discovery factory.
 * Inspects runtime environment for native WebView messaging capabilities:
 * 1. iOS WebKit message handler (`window.webkit.messageHandlers[name]`)
 * 2. Android Modern WebMessageListener (`window[name]`)
 * 3. Android Legacy JavascriptInterface (`window[name]`)
 *
 * Returns a unified `NativeEndpoint` platform adapter, or `null` if no platform
 * endpoint is available.
 */
function createNativeEndpoint(
  endpointName         = DEFAULT_BRIDGE_NAME,
)                        {
  const name =
    (typeof endpointName === "string" ? endpointName : "").trim() ||
    DEFAULT_BRIDGE_NAME;

  if (IOSEndpoint.isAvailable(name)) {
    return new IOSEndpoint(name);
  }

  if (AndroidModernEndpoint.isAvailable(name)) {
    return new AndroidModernEndpoint(name);
  }

  if (AndroidLegacyEndpoint.isAvailable(name)) {
    return new AndroidLegacyEndpoint(name);
  }

  return null;
}

// ---- bridge/metadata.ts ----
                                                                            
                                                                               

/**
 * Registry maintaining runtime native capability metadata.
 */
class MetadataRegistry {
                  protocolVersion        ;
                  bridgeVersion        ;
                  sessionId        ;
                  rawPayload                       ;
                   capabilitiesByPath = new Map                          ();
                   knownNamespaces = new Set        ();
  /** Direct child member/namespace names per parent path ("" = root). */
                   childrenByPath = new Map                     ();

  constructor(payload                       ) {
    this.rawPayload = payload;
    this.protocolVersion = payload.protocolVersion;
    this.bridgeVersion = payload.bridgeVersion;
    this.sessionId = payload.sessionId;
    const shadowedRootNames = new Set        ();

    for (const capPayload of payload.capabilities) {
      const capability                   = {
        path: capPayload.path,
        kind: capPayload.kind,
        readable: capPayload.readable ?? true,
        writable: capPayload.writable ?? false,
      };
      this.capabilitiesByPath.set(capPayload.path, capability);

      // Index prefix namespaces (e.g. "systemBars:hideStatusBar" -> namespace "systemBars")
      const segments = capPayload.path.split(PATH_SEPARATOR);
      const rootName = segments[0];
      if (rootName !== undefined && RESERVED_ROOT_NAMES.has(rootName)) {
        shadowedRootNames.add(rootName);
      }
      for (let i = 1; i < segments.length; i++) {
        const nsPath = segments.slice(0, i).join(PATH_SEPARATOR);
        this.knownNamespaces.add(nsPath);
      }
      if (capability.kind === "namespace") {
        this.knownNamespaces.add(capPayload.path);
      }

      // Index every segment as a child of its parent path
      let parent = "";
      for (const segment of segments) {
        let children = this.childrenByPath.get(parent);
        if (!children) {
          children = new Set        ();
          this.childrenByPath.set(parent, children);
        }
        children.add(segment);
        parent = parent === "" ? segment : `${parent}${PATH_SEPARATOR}${segment}`;
      }
    }

    if (
      shadowedRootNames.size > 0 &&
      typeof console !== "undefined" &&
      typeof console.warn === "function"
    ) {
      console.warn(
        `[NativeBridge] Native exposes root member(s) ${Array.from(shadowedRootNames)
          .map((name) => `"${name}"`)
          .join(", ")} whose names are reserved by the bridge proxy ` +
          `(${Array.from(RESERVED_ROOT_NAMES).join(", ")}); they are unreachable from JS. Rename them on native.`,
      );
    }
  }

  /**
   * Names of the direct children (members and namespaces) of `path` ("" for the root).
   */
         childrenOf(path        )           {
    return Array.from(this.childrenByPath.get(path) ?? []);
  }

         hasCapability(path        )          {
    return this.capabilitiesByPath.has(path);
  }

         getCapability(path        )                               {
    return this.capabilitiesByPath.get(path);
  }

         isNamespace(path        )          {
    return this.knownNamespaces.has(path);
  }

         isFunction(path        )          {
    const cap = this.capabilitiesByPath.get(path);
    return cap?.kind === "function";
  }

         isProperty(path        )          {
    const cap = this.capabilitiesByPath.get(path);
    return cap?.kind === "property";
  }

         isReadable(path        )          {
    const cap = this.capabilitiesByPath.get(path);
    return cap?.readable ?? false;
  }

         isWritable(path        )          {
    const cap = this.capabilitiesByPath.get(path);
    return cap?.writable ?? false;
  }
}

// ---- bridge/proxy.ts ----
                                                          
                                                          
        
                      
                       
                                
             
                     
                  
                                 
                                                      
                                                              

/**
 * Reports failures of fire-and-forget property assignments (`bridge.ns.prop = value`).
 */
                                                                      

/**
 * Explicit helpers available at every level of the bridge. `$` can never appear in a native
 * member name (native identifiers are `[A-Za-z_][A-Za-z0-9_]*`), so these never shadow native members.
 *
 * - `$get(name)`: reads a property (resolves `null` when native does not expose a readable property).
 * - `$set(name, value)`: writes a property and resolves once native acknowledged it; rejects with
 *   native/transport errors or `BridgeReadOnlyError` (unlike the fire-and-forget assignment).
 * - `$has(name?)`: whether native exposes `name` (or this namespace) — explicit feature detection,
 *   since unsupported functions resolve `null` (NOOP) instead of failing. `false` once disposed.
 * - `$disposed`: `true` once the bridge was disposed (a boolean, not a function). A disposed bridge
 *   rejects every call (NOOP members included) with `BridgeTransportError`; build a new one instead.
 *
 * The root proxy additionally reserves `toString`, `toJSON`, `onEvent` and `dispose`
 * (see `RESERVED_ROOT_NAMES`).
 */
const HELPER_NAMES = new Set(["$get", "$set", "$has", "$disposed"]);

function joinPath(basePath        , prop        )         {
  return basePath === "" ? prop : `${basePath}${PATH_SEPARATOR}${prop}`;
}

function toBridgeArgs(args           )                {
  // `undefined` → `null` (JSON has no undefined); deeper validation happens in the transport.
  return args.map((arg) => (arg === undefined ? null : (arg               )));
}

function defaultAssignmentErrorReporter(error         , path        )       {
  if (typeof console !== "undefined" && typeof console.warn === "function") {
    console.warn(`[NativeBridge] Writing property "${path}" failed:`, error);
  }
}

/**
 * Shared, path-independent behaviour of root and nested proxies.
 */
function createPathOperations(
  transport                 ,
  metadata                  ,
  reportAssignmentError                         ,
) {
  const disposedError = (path        )                       =>
    new BridgeTransportError(
      `Native bridge "${transport.endpointName}" is disposed; "${path}" is no longer available.`,
    );

  const invoke = (path        , args           )                              => {
    if (transport.isDisposed) {
      return Promise.reject(disposedError(path));
    }
    if (metadata.hasCapability(path) && metadata.isFunction(path)) {
      return transport.invoke(path, toBridgeArgs(args));
    }
    // NOOP Semantics: If member is in frontend contract but unsupported in native metadata,
    // resolve cleanly according to contract Promise return shape.
    return Promise.resolve(null);
  };

  const write = (path        , value         )                => {
    if (transport.isDisposed) {
      return Promise.reject(disposedError(path));
    }
    if (!metadata.hasCapability(path)) {
      // NOOP for unsupported property setters
      return Promise.resolve();
    }
    if (!metadata.isWritable(path)) {
      return Promise.reject(new BridgeReadOnlyError(path));
    }
    const bridgeValue = value === undefined ? null : (value               );
    return transport.set(path, bridgeValue);
  };

  /** Proxy `set` trap behaviour: synchronous read-only error, async errors reported (not swallowed). */
  const assign = (path        , value         )          => {
    if (metadata.hasCapability(path) && !metadata.isWritable(path)) {
      throw new BridgeReadOnlyError(path);
    }
    // Avoid unhandledrejection events in the browser while still surfacing failures.
    void write(path, value).catch((error         ) =>
      reportAssignmentError(error, path),
    );
    return true;
  };

  const has = (path        )          =>
    !transport.isDisposed &&
    (metadata.hasCapability(path) || metadata.isNamespace(path));

  const helper = (basePath        , name        )          => {
    switch (name) {
      case "$get":
        return (member        )                              => {
          const path = joinPath(basePath, String(member));
          if (transport.isDisposed) {
            return Promise.reject(disposedError(path));
          }
          if (metadata.isProperty(path) && metadata.isReadable(path)) {
            return transport.get(path);
          }
          return Promise.resolve(null);
        };
      case "$disposed":
        return transport.isDisposed;
      case "$set":
        return (member        , value         )                =>
          write(joinPath(basePath, String(member)), value);
      case "$has":
        return (member         )          =>
          member === undefined
            ? basePath === ""
              ? !transport.isDisposed
              : has(basePath)
            : has(joinPath(basePath, String(member)));
      default:
        return undefined;
    }
  };

  /** Traps that make `in`, `Object.keys`, spread and devtools reflect native capabilities. */
  const reflectionTraps = (basePath        )                       => ({
    has(target, prop) {
      if (typeof prop === "symbol" || prop === "then") {
        return Reflect.has(target, prop);
      }
      return (
        HELPER_NAMES.has(prop) ||
        has(joinPath(basePath, prop)) ||
        Reflect.has(target, prop)
      );
    },
    ownKeys() {
      return transport.isDisposed ? [] : metadata.childrenOf(basePath);
    },
    getOwnPropertyDescriptor(target, prop) {
      if (
        typeof prop === "string" &&
        prop !== "then" &&
        has(joinPath(basePath, prop))
      ) {
        // Values are resolved lazily through the `get` trap (reading a property calls native).
        return { configurable: true, enumerable: true, writable: true, value: undefined };
      }
      const own = Reflect.getOwnPropertyDescriptor(target, prop);
      // Hide the dummy target's own `length`/`name` so they do not look like native members.
      return own?.configurable ? undefined : own;
    },
  });

  return { invoke, assign, helper, reflectionTraps };
}

/**
 * Creates a developer-facing Proxy object for NativeBridge.
 * Translates JavaScript property paths (e.g. `bridge.systemBars.hideStatusBar()`)
 * into protocol paths (`systemBars:hideStatusBar`).
 * Enforces NOOP semantics for contract members missing in runtime metadata.
 * Safely handles `then`, symbols, and inspection methods.
 */
function createBridgeProxy                  (
  transport                 ,
  metadata                  ,
  basePath         = "",
  session                      ,
)    {
  const reportAssignmentError                          =
    session?.onAssignmentError ?? defaultAssignmentErrorReporter;
  const ops = createPathOperations(transport, metadata, reportAssignmentError);

  // Empty callable dummy target for Proxy wrapping (arrow function: no non-configurable `prototype`).
  const NativeBridgeProxyTarget = (() => undefined)                     ;

  const proxy = new Proxy(NativeBridgeProxyTarget, {
    ...ops.reflectionTraps(basePath),

    get(_target, prop) {
      // 1. Prevent Proxy from acting like a Promise when awaited
      if (prop === "then") {
        return undefined;
      }

      // 2. Handle JS Symbols gracefully
      if (typeof prop === "symbol") {
        if (prop === Symbol.toStringTag) {
          return `NativeBridge(${transport.endpointName})`;
        }
        return undefined;
      }

      // 3. Handle inspection and utility methods on root bridge proxy (RESERVED_ROOT_NAMES)
      if (basePath === "") {
        if (prop === "toString") {
          return () => `[NativeBridge ${transport.endpointName}]`;
        }
        if (prop === "toJSON") {
          return () => ({
            endpoint: transport.endpointName,
            sessionId: transport.sessionId,
            protocolVersion: metadata.protocolVersion,
          });
        }
        if (prop === "onEvent") {
          return (eventName        , handler                    ) =>
            transport.onEvent(eventName, handler);
        }
        if (prop === "dispose") {
          return () => (session ? session.dispose() : transport.dispose());
        }
      }

      // 4. Explicit helpers ($get / $set / $has)
      if (HELPER_NAMES.has(prop)) {
        return ops.helper(basePath, prop);
      }

      // Build colon-separated protocol path
      const currentPath = joinPath(basePath, prop);

      // 5. If metadata explicitly marks this path as a Property, read property value
      if (metadata.isProperty(currentPath)) {
        if (metadata.isReadable(currentPath)) {
          return transport.get(currentPath);
        }
        // Write-only property returns undefined when read directly
        return undefined;
      }

      // 6. Support function calls directly on the property
      return createBridgeProxyInternal(
        transport,
        metadata,
        currentPath,
        ops,
        (...args           ) => ops.invoke(currentPath, args),
      );
    },

    set(_target, prop, value) {
      if (typeof prop === "symbol" || prop === "then") {
        return false;
      }
      return ops.assign(joinPath(basePath, prop), value);
    },

    apply(_target, _thisArg, argArray) {
      // Handles function invocation when proxy itself is invoked
      if (basePath === "") {
        return undefined;
      }
      return ops.invoke(basePath, argArray);
    },
  });

  return proxy                ;
}

/**
 * Internal nested proxy creation helper connecting function invocation & path traversal.
 */
function createBridgeProxyInternal                  (
  transport                 ,
  metadata                  ,
  currentPath        ,
  ops                                         ,
  functionHandler                                                     ,
)    {
  return new Proxy(functionHandler                     , {
    ...ops.reflectionTraps(currentPath),

    get(_target, prop) {
      if (prop === "then") {
        return undefined;
      }
      if (typeof prop === "symbol") {
        return undefined;
      }
      if (HELPER_NAMES.has(prop)) {
        return ops.helper(currentPath, prop);
      }

      const childPath = joinPath(currentPath, prop);

      if (metadata.isProperty(childPath)) {
        if (metadata.isReadable(childPath)) {
          return transport.get(childPath);
        }
        return undefined;
      }

      return createBridgeProxyInternal(
        transport,
        metadata,
        childPath,
        ops,
        (...args           ) => ops.invoke(childPath, args),
      );
    },

    set(_target, prop, value) {
      if (typeof prop === "symbol" || prop === "then") {
        return false;
      }
      return ops.assign(joinPath(currentPath, prop), value);
    },

    apply(_target, _thisArg, argArray) {
      return functionHandler(...argArray);
    },
  })                ;
}

// ---- bridge/native-bridge.ts ----
             
                     
                  
                                 
                                                      
                                               
                                                              

/**
 * Concrete session container for initialized NativeBridge instances.
 */
class NativeBridgeSession {
                  endpointName        ;
                  transport                 ;
                  metadata                  ;
  /** Receives failures of fire-and-forget property assignments (`bridge.ns.prop = value`). */
                  onAssignmentError 
                                              
               ;
          rootProxy          = null;

  constructor(
    endpointName        ,
    transport                 ,
    metadata                  ,
    onAssignmentError                                         ,
  ) {
    this.endpointName = endpointName;
    this.transport = transport;
    this.metadata = metadata;
    this.onAssignmentError = onAssignmentError;
  }

  /**
   * Returns a cached typed Proxy object matching frontend contract T.
   */
         getProxy                  ()    {
    if (!this.rootProxy) {
      this.rootProxy = createBridgeProxy   (
        this.transport,
        this.metadata,
        "",
        this,
      );
    }
    return this.rootProxy     ;
  }

  /**
   * Subscribe to native events directly via session.
   */
         onEvent(eventName        , handler                    )             {
    return this.transport.onEvent(eventName, handler);
  }

  /**
   * Dispose bridge session, remove from session cache if current owner, and clean up underlying transport.
   */
         dispose()       {
    this.rootProxy = null;
    evictBridgeSession(this.endpointName, this);
    this.transport.dispose();
  }
}

// ---- bridge/build-native-bridge.ts ----
                                                               
                                                                      
                                                                          
                                                 
                                                         

/**
 * Configuration options for buildNativeBridge().
 */
                                     
     
                                                              
     
                  
     
                                                                                                   
                                                                                             
                                                                      
     
                     
     
                                                                                             
                                                                              
     
                                       
     
                                                                                                    
                                                                                                               
                                   
     
                                                   
 

/**
 * Cache for active bridge sessions keyed by endpoint registration name.
 */
const bridgeCache = new Map                             ();

/**
 * Map tracking in-flight initialization promises to prevent duplicate concurrent initialization requests.
 */
const initPromises = new Map                                      ();

/**
 * Generation counter for invalidating in-flight initialization tasks when clearNativeBridgeCache is called.
 */
let cacheGeneration = 0;

/**
 * Evicts a session from the active session cache by endpoint name if it matches the current owner.
 */
function evictBridgeSession(
  endpointName        ,
  sessionToEvict                      ,
)       {
  const name =
    (typeof endpointName === "string" ? endpointName : "").trim() ||
    DEFAULT_BRIDGE_NAME;
  const current = bridgeCache.get(name);
  if (!sessionToEvict || current === sessionToEvict) {
    bridgeCache.delete(name);
  }
}

/**
 * Constructs or retrieves a cached NativeBridge instance matching frontend contract `T`.
 *
 * Handles endpoint discovery, initialization handshake, capability metadata caching,
 * and concurrent request deduplication.
 *
 * Sessions are cached per endpoint name, so the options of the first successful call apply
 * ("first call wins"); later calls return the cached bridge and only use their `onInitError`.
 *
 * @param endpointName Registration name of the native endpoint (default: "NativeBridge")
 * @param options Build & debug options
 * @returns Promise resolving to typed proxy `T`, or `null` if native endpoint is unavailable.
 */
async function buildNativeBridge 
                                             
 (
  endpointName         = DEFAULT_BRIDGE_NAME,
  options                     ,
)                    {
  const name =
    (typeof endpointName === "string" ? endpointName : "").trim() ||
    DEFAULT_BRIDGE_NAME;

  if (options?.debug) {
    console.log(`[NativeBridge Debug] buildNativeBridge("${name}") requested.`);
  }

  // 1. Return existing active bridge instance if cached
  const existingSession = bridgeCache.get(name);
  if (existingSession) {
    if (options?.debug) {
      console.log(
        `[NativeBridge Debug] Returning cached session for "${name}" (options of the first call apply).`,
      );
    }
    return existingSession.getProxy   ();
  }

  // 2. Reuse in-flight initialization promise if concurrent initialization is currently running
  const inFlightPromise = initPromises.get(name);
  if (inFlightPromise) {
    try {
      const session = await inFlightPromise;
      return session.getProxy   ();
    } catch (err) {
      if (options?.onInitError && err instanceof Error) {
        options.onInitError(err);
      }
      return null;
    }
  }

  // Capture current cache generation to detect cache clearing during init
  const currentGeneration = cacheGeneration;

  // 3. Initiate new bridge session
  const initTask = (async ()                               => {
    const endpoint = createNativeEndpoint(name);
    if (!endpoint) {
      const err = new Error(
        `No native endpoint object found on window for "${name}".`,
      );
      if (options?.onInitError) {
        options.onInitError(err);
      }
      throw err;
    }

    if (options?.debug) {
      console.log(
        `[NativeBridge Debug] Discovered endpoint "${name}" on platform: ${endpoint.platform}`,
      );
    }

    const transport = new DefaultNativeTransport(endpoint, {
      defaultTimeoutMs: options?.timeoutMs,
    });

    try {
      const metadataPayload = await transport.initialize();

      if (currentGeneration !== cacheGeneration) {
        transport.dispose();
        throw new Error(
          `Bridge cache was cleared while endpoint "${name}" was initializing.`,
        );
      }

      const metadataRegistry = new MetadataRegistry(metadataPayload);
      const session = new NativeBridgeSession(
        name,
        transport,
        metadataRegistry,
        options?.onError,
      );

      bridgeCache.set(name, session);
      return session;
    } catch (err) {
      // Release the endpoint listener and window receive callbacks of the failed attempt.
      transport.dispose();
      if (options?.onInitError && err instanceof Error) {
        options.onInitError(err);
      }
      throw err;
    }
  })();

  initPromises.set(name, initTask);

  try {
    const session = await initTask;
    return session.getProxy   ();
  } catch (error) {
    if (options?.debug) {
      console.warn(
        `[NativeBridge Debug] buildNativeBridge("${name}") failed to initialize:`,
        error,
      );
    }
    return null;
  } finally {
    if (initPromises.get(name) === initTask) {
      initPromises.delete(name);
    }
  }
}

/**
 * Clears cached bridge sessions and disposes underlying transports.
 * Primarily useful for testing or WebView re-navigation teardown.
 */
function clearNativeBridgeCache()       {
  cacheGeneration++;
  for (const session of bridgeCache.values()) {
    session.dispose();
  }
  bridgeCache.clear();
  initPromises.clear();
}

return { buildNativeBridge, clearNativeBridgeCache, BridgeError, BridgeInitializationError, BridgeTransportError, BridgeTimeoutError, BridgeProtocolError, BridgeNativeError, BridgeUnsupportedError, BridgeReadOnlyError, PROTOCOL_VERSION, CLIENT_VERSION };
})();
if (typeof globalThis !== "undefined") { globalThis.WebViewBridge = WebViewBridge; }
