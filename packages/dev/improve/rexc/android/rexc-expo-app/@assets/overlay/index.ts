import { registerRootComponent } from 'expo';

import App from './App';
// The Rexc spike's test harness: runs in every React host, with or without a surface.
import './rexcHarness';

registerRootComponent(App);
