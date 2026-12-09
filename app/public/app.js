(function () {
  'use strict';

  var loadedCommit = document.body.dataset.commit;
  var loadedEnvironment = document.body.dataset.environment;

  // Placing an order.
  var orderButton = document.getElementById('order-now');
  var confirmation = document.getElementById('order-confirmation');
  if (orderButton && confirmation) {
    orderButton.addEventListener('click', function () {
      confirmation.hidden = false;
    });
  }

  // Show the build time in the viewer's own time zone.
  var builtAt = document.getElementById('built-at');
  if (builtAt && builtAt.dateTime) {
    var when = new Date(builtAt.dateTime);
    if (!isNaN(when.getTime())) {
      builtAt.textContent = when.toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
    }
  }

  // Reload on our own when a different build starts running here, so nobody has
  // to press refresh. Two matching answers in a row are needed, because an old
  // and a new pod can both answer for a moment while Kubernetes swaps them.
  var status = document.getElementById('live-status');
  var seenDifferent = 0;

  function check() {
    fetch('/version', { cache: 'no-store' })
      .then(function (response) {
        if (!response.ok) throw new Error('HTTP ' + response.status);
        return response.json();
      })
      .then(function (running) {
        var different = running.commit !== loadedCommit || running.environment !== loadedEnvironment;
        seenDifferent = different ? seenDifferent + 1 : 0;
        if (status) status.textContent = different ? 'New version found. Reloading.' : 'Watching for a new version';
        if (seenDifferent >= 2) window.location.reload();
      })
      .catch(function () {
        if (status) status.textContent = 'Reconnecting';
      })
      .finally(function () {
        window.setTimeout(check, 2000);
      });
  }

  window.setTimeout(check, 2000);
})();
