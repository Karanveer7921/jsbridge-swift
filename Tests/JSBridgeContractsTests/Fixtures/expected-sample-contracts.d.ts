export interface AccountProfile {
  user_id: string;
  tags: Array<string>;
  status: AccountStatus;
}

export interface User {
  name: string;
  age: number;
}

export interface Page<T> {
  items: Array<T>;
  total: number;
}

export type Priority =
  | "low" | "high";

export type AccountStatus =
  | "ACTIVE" | "PENDING" | "SUSPENDED";

export interface IDefaultBridgeContract {
  ping(): Promise<string>;
}

export interface ICustomApiContract {
  doMagic(prefix: string, value: number): Promise<string>;
  readonly activeState: Promise<boolean>;
}

export interface IDataBridgeContract {
  getProfile(id: string): Promise<AccountProfile>;
  processMap(metadata: Record<string, string>): Promise<number>;
  processProfileMap(map: Record<string, AccountProfile>): Promise<Array<AccountProfile>>;
  getProfilesList(): Promise<Array<AccountProfile>>;
  /** ISO 8601 Date string for native Date */
  getTimestamp(): Promise<KDate>;
  echoAny(value: KAny): Promise<KAny>;
}

export interface IErrorBridgeContract {
  triggerFailure(): Promise<void>;
  readonly readOnlyConfig: Promise<string>;
}

export interface IObjectBridgeContract {
  getUser(): Promise<User>;
  setUser(user: User): Promise<void>;
}

export interface IStorageUtilsContract {
  getValue(key: string): Promise<string | null>;
  setValue(key: string, value: string): Promise<void>;
  clear(): Promise<void>;
  readonly theme: Promise<string>;
}

export interface ITypedContract {
  sumInts(values: Array<number>): Promise<number>;
  uniqueCount(values: Array<string>): Promise<number>;
  arrayLength(values: Array<string>, extra: Array<number>): Promise<number>;
  nested(matrix: Array<Array<number>>, lookup: Record<string, Array<AccountProfile>>): Promise<string>;
  keyed(byId: Record<string, string>): Promise<string>;
  page(items: Array<User>): Promise<Page<User>>;
  echoPage(page: Page<string>): Promise<Page<string>>;
  greet(name?: string, punctuation?: string, times?: number): Promise<string>;
  optionalMiddle(a: number, b?: string | null, c?: number): Promise<string>;
  priority(p: Priority): Promise<Priority>;
  /** ISO 8601 Date string for native Date */
  laterThan(a: KDate, seconds: number): Promise<KDate>;
  notANumber(): Promise<number>;
  get tags(): Promise<Array<string>>;
  set tags(value: Array<string>);
  get limits(): Promise<Record<string, number>>;
  set limits(value: Record<string, number>);
}

export interface INestedBridgeContract {
  ping(): Promise<string>;
}

export interface IUserContract {
  greet(name: string): Promise<string>;
  readonly userId: Promise<string>;
}

export interface RootBridgeContract {
  platform(): Promise<string>;
  echo(message: string): Promise<string>;
}

export interface NativeBridgeContract extends RootBridgeContract {
  readonly defaultBridge: IDefaultBridgeContract;
  readonly customApi: ICustomApiContract;
  readonly dataBridge: IDataBridgeContract;
  readonly errorBridge: IErrorBridgeContract;
  readonly objectBridge: IObjectBridgeContract;
  readonly storageUtils: IStorageUtilsContract;
  readonly typed: ITypedContract;
  readonly nestedBridge: INestedBridgeContract;
  readonly user: IUserContract;
}
