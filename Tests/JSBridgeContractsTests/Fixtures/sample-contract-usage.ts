// Uses every member of the sample contract the way a web app does. It must type-check against the Swift-generated
// contract and against the Kotlin-generated one, so it names no date alias (KDate on iOS, KInstant on Android).
import type { NativeBridgeContract } from "./native-bridge-contracts";

declare const bridge: NativeBridgeContract;

export async function useEveryMember(): Promise<void> {
  const platform: string = await bridge.platform();
  const echoed: string = await bridge.echo("hello");

  const greeting: string = await bridge.user.greet("Ann");
  const userId: string = await bridge.user.userId;

  const stored: string | null = await bridge.storageUtils.getValue("key");
  await bridge.storageUtils.setValue("key", "value");
  await bridge.storageUtils.clear();
  const theme: string = await bridge.storageUtils.theme;

  const user = await bridge.objectBridge.getUser();
  const userName: string = user.name;
  const userAge: number = user.age;
  await bridge.objectBridge.setUser({ name: "Ann", age: 30 });

  const pong: string = await bridge.defaultBridge.ping();
  const nestedPong: string = await bridge.nestedBridge.ping();

  const magic: string = await bridge.customApi.doMagic("prefix", 7);
  const active: boolean = await bridge.customApi.activeState;

  const profile = await bridge.dataBridge.getProfile("1");
  const profileKey: string = profile.user_id;
  const profileTags: string[] = profile.tags;
  const status: "ACTIVE" | "PENDING" | "SUSPENDED" = profile.status;
  const entries: number = await bridge.dataBridge.processMap({ a: "b" });
  const fromMap = await bridge.dataBridge.processProfileMap({
    first: { user_id: "1", tags: ["admin"], status: "ACTIVE" },
  });
  const firstFromMap: string | undefined = fromMap[0]?.user_id;
  const listed = await bridge.dataBridge.getProfilesList();
  const timestamp: string = await bridge.dataBridge.getTimestamp();
  const anything = await bridge.dataBridge.echoAny({ nested: [1, "two", null, true] });
  await bridge.dataBridge.echoAny(42);

  await bridge.errorBridge.triggerFailure();
  const config: string = await bridge.errorBridge.readOnlyConfig;

  const sum: number = await bridge.typed.sumInts([1, 2, 3]);
  const unique: number = await bridge.typed.uniqueCount(["a", "a"]);
  const length: number = await bridge.typed.arrayLength(["a"], [1]);
  const nested: string = await bridge.typed.nested([[1.5, 2]], {
    group: [{ user_id: "1", tags: [], status: "PENDING" }],
  });
  const keyed: string = await bridge.typed.keyed({ "1": "one" });
  const page = await bridge.typed.page([{ name: "Ann", age: 30 }]);
  const pageUser: string | undefined = page.items[0]?.name;
  const total: number = page.total;
  const echoedPage = await bridge.typed.echoPage({ items: ["a"], total: 1 });
  const pageItems: string[] = echoedPage.items;
  const defaults: string[] = [
    await bridge.typed.greet(),
    await bridge.typed.greet("Ann"),
    await bridge.typed.greet("Ann", "?", 2),
    await bridge.typed.optionalMiddle(1),
    await bridge.typed.optionalMiddle(1, null),
    await bridge.typed.optionalMiddle(1, "b", 3),
  ];
  const priority: "low" | "high" = await bridge.typed.priority("low");
  const later: string = await bridge.typed.laterThan(timestamp, 60);
  const notANumber: number = await bridge.typed.notANumber();
  bridge.typed.tags = ["x", "y"];
  const tags: string[] = await bridge.typed.tags;
  bridge.typed.limits = { max: 10 };
  const limits: Record<string, number> = await bridge.typed.limits;

  console.log(platform, echoed, greeting, userId, stored, theme, userName, userAge, pong, nestedPong, magic, active);
  console.log(profileKey, profileTags, status, entries, firstFromMap, listed, anything, config, sum, unique, length);
  console.log(nested, keyed, pageUser, total, pageItems, defaults, priority, later, notANumber, tags, limits);
}

// Reading a writable property gives a promise; assigning takes the plain value.
// @ts-expect-error -- a promise is not assignable to the setter's value type
bridge.typed.tags = Promise.resolve(["x"]);
// @ts-expect-error -- read-only properties cannot be assigned
bridge.user.userId = "other";
// @ts-expect-error -- a required parameter cannot be left out
bridge.typed.optionalMiddle();

declare const console: { log(...values: unknown[]): void };
