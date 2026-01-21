import {defineConfig} from '@junobuild/config';

export default defineConfig({
  satellite: {
    ids: {
      development: '<DEV_SATELLITE_ID>',
      production: 'ljmhm-myaaa-aaaal-astzq-cai'
    },
    source: 'out',
    predeploy: ['npm run build']
  }
});
