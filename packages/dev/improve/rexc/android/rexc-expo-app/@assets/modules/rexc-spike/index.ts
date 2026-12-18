import { requireNativeModule } from 'expo-modules-core';

export type Point = { x: number; y: number };
export type Ping = { count: number; source: string };
export type Subscription = { remove(): void };

/** The Rexc module: the one instance Rust also calls. */
export type RexcSpikeModule = {
  add(a: number, b: number): number;
  greet(name: string): string;
  centroid(points: Point[]): Point;
  note: string;
  readonly constructionCount: number;
  identity(): number;
  environment(): string;
  emitPing(count: number, source: string): void;
  emitPulse(n: number): void;
  pulseObservers(): string;
  apply(value: number, transform: (value: number) => number): number;
  /** JavaScript-only (`@JS`): Rust's bindings have no such member. */
  report(key: string, value: string): void;
  addListener(event: 'ping', listener: (ping: Ping) => void): Subscription;
  addListener(event: 'pulse', listener: (n: number) => void): Subscription;
  addListener(event: 'command', listener: (command: string) => void): Subscription;
};

/** A plain `@ExpoModule` beside it: created per React host, as stock Expo does. */
export type PlainSpikeModule = {
  describe(): string;
};

export const RexcSpike = requireNativeModule<RexcSpikeModule>('RexcSpike');
export const PlainSpike = requireNativeModule<PlainSpikeModule>('PlainSpike');
