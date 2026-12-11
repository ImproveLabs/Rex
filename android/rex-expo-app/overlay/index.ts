import { registerRootComponent } from 'expo';

import App from './App';
// The Rex spike's test harness: runs in every React host, with or without a surface.
import './rexHarness';

registerRootComponent(App);
