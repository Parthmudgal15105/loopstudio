(function (root, factory) {
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else root.CaptureStart = api;
})(globalThis, function () {
  return {
    async acquireIfCurrent(acquire, isCurrent) {
      const stream = await acquire();
      if (!isCurrent()) {
        stream.getTracks().forEach(track => track.stop());
        return null;
      }
      return stream;
    },
  };
});
