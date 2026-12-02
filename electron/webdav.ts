// Compatibility entrypoint. WebDAV now shares the validated cloud transport.
export { registerCloudSyncHandlers as registerWebdavHandlers } from './cloudSync'
