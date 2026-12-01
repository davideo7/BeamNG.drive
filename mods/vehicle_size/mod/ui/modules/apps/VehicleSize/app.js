angular.module('beamng.apps')
.directive('vehicleSize', [function () {
  'use strict'

  var STYLE =
    '.vsz-root{box-sizing:border-box;width:100%;height:100%;padding:10px 12px;display:flex;flex-direction:column;' +
      'justify-content:space-between;font-family:inherit;color:#f2f4f7;background:rgba(18,20,26,0.82);' +
      'border-radius:6px;user-select:none;}' +
    '.vsz-head{display:flex;align-items:baseline;justify-content:space-between;}' +
    '.vsz-title{font-size:12px;letter-spacing:0.12em;text-transform:uppercase;color:#aab2bf;}' +
    '.vsz-value{font-size:26px;font-weight:700;line-height:1;font-variant-numeric:tabular-nums;color:#3fb7e8;}' +
    '.vsz-value.vsz-stock{color:#d6dae1;}' +
    '.vsz-slider{-webkit-appearance:none;appearance:none;width:100%;height:22px;margin:6px 0 2px;background:transparent;cursor:pointer;}' +
    '.vsz-slider:focus{outline:none;}' +
    '.vsz-slider:disabled{cursor:default;opacity:0.5;}' +
    '.vsz-slider::-webkit-slider-runnable-track{height:6px;border-radius:3px;' +
      'background:linear-gradient(to right,#3fb7e8 0%,#3fb7e8 var(--vsz-fill),#3a404c var(--vsz-fill),#3a404c 100%);}' +
    '.vsz-slider::-webkit-slider-thumb{-webkit-appearance:none;width:18px;height:18px;margin-top:-6px;border-radius:50%;' +
      'background:#fff;border:3px solid #3fb7e8;box-shadow:0 1px 4px rgba(0,0,0,0.5);}' +
    '.vsz-scale{display:flex;justify-content:space-between;font-size:10px;color:#7d8696;margin-bottom:6px;}' +
    '.vsz-presets{display:flex;gap:4px;}' +
    '.vsz-btn{flex:1;padding:4px 0;font-size:12px;font-weight:600;color:#d6dae1;background:#2a2f39;border:1px solid #3a404c;' +
      'border-radius:4px;cursor:pointer;}' +
    '.vsz-btn:hover{background:#353b47;}' +
    '.vsz-btn:disabled{opacity:0.5;cursor:default;}' +
    '.vsz-btn.vsz-on{color:#141414;background:#3fb7e8;border-color:#3fb7e8;}' +
    '.vsz-status{display:flex;align-items:center;gap:6px;margin-top:7px;font-size:11px;color:#aab2bf;min-height:14px;}' +
    '.vsz-dot{width:7px;height:7px;border-radius:50%;background:#5b6372;flex:none;}' +
    '.vsz-dot.vsz-busy{background:#3fb7e8;box-shadow:0 0 6px #3fb7e8;}'

  var PRESETS = [0.5, 1, 2, 3, 5]

  function formatSize (v) {
    return String(Math.round(Number(v) * 100) / 100)
  }

  return {
    template:
      '<div class="bngApp vsz-root">' +
        '<style>' + STYLE + '</style>' +
        '<div>' +
          '<div class="vsz-head">' +
            '<span class="vsz-title">Vehicle Size</span>' +
            '<span class="vsz-value" ng-class="{\'vsz-stock\': isStock()}">{{ format(value) }}&times;</span>' +
          '</div>' +
          '<input class="vsz-slider" type="range" min="{{ min }}" max="{{ max }}" step="0.05" ' +
            'ng-disabled="!canResize()" style="--vsz-fill: {{ fillPercent() }}%">' +
          '<div class="vsz-scale"><span>{{ format(min) }}&times; smaller</span><span>{{ format(max) }}&times; bigger</span></div>' +
          '<div class="vsz-presets">' +
            '<button class="vsz-btn" ng-repeat="p in presets" ng-disabled="!canResize()" ng-class="{\'vsz-on\': isPreset(p)}" ' +
              'ng-click="choose(p)">{{ format(p) + \'×\' }}</button>' +
          '</div>' +
        '</div>' +
        '<div class="vsz-status">' +
          '<span class="vsz-dot" ng-class="{\'vsz-busy\': busy}"></span>' +
          '<span>{{ statusText() }}</span>' +
        '</div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    scope: true,
    link: function (scope, element) {
      scope.min = 0.5
      scope.max = 5
      scope.value = 1
      scope.presets = PRESETS
      scope.busy = false
      scope.hasVehicle = true
      scope.reason = null
      scope.format = formatSize

      var slider = element[0].querySelector('.vsz-slider')
      var dragging = false
      var lastUserInput = 0
      var ECHO_IGNORE = 600 // ms: ignore the game's state for a moment after the user picks a size

      function lua (code) {
        if (window.bngApi && bngApi.engineLua) bngApi.engineLua(code)
      }

      // rebuilding a vehicle is heavy, so the size is only sent when the slider is released or a preset clicked
      function apply (value) {
        lastUserInput = Date.now()
        lua('local e = rawget(_G, "vehicleSize") if e then e.setSize(' + Number(value).toFixed(2) + ') end')
      }

      function setValue (value, fromSlider) {
        value = Math.min(scope.max, Math.max(scope.min, Math.round(Number(value) * 100) / 100))
        if (isNaN(value)) return
        scope.value = value
        if (!fromSlider) slider.value = String(value)
      }

      scope.isStock = function () { return Math.abs(scope.value - 1) < 0.01 }
      scope.canResize = function () { return scope.hasVehicle && !scope.reason && !scope.busy }
      scope.fillPercent = function () { return ((scope.value - scope.min) / (scope.max - scope.min)) * 100 }
      scope.isPreset = function (p) { return Math.abs(scope.value - p) < 0.01 }
      scope.choose = function (p) {
        setValue(p, false)
        apply(p)
      }

      scope.statusText = function () {
        if (!scope.hasVehicle) return 'No vehicle'
        if (scope.reason) return scope.reason
        if (scope.busy) return 'Rebuilding vehicle...'
        if (dragging) return 'Release to resize (rebuilds and repairs)'
        if (scope.isStock()) return 'Stock size'
        return 'Resized to ' + formatSize(scope.value) + '×'
      }

      slider.addEventListener('input', function () {
        dragging = true
        var v = parseFloat(slider.value)
        scope.$evalAsync(function () { setValue(v, true) })
      })
      slider.addEventListener('change', function () {
        dragging = false
        var v = parseFloat(slider.value)
        scope.$evalAsync(function () {
          setValue(v, true)
          apply(scope.value)
        })
        // give the keyboard back to the game so the arrow keys keep driving
        slider.blur()
      })

      scope.$on('VehicleSizeState', function (event, data) {
        if (!data) return
        scope.$evalAsync(function () {
          if (typeof data.min === 'number') scope.min = data.min
          if (typeof data.max === 'number') scope.max = data.max
          scope.hasVehicle = data.hasVehicle !== false
          scope.busy = !!data.busy
          scope.reason = data.reason || null
          if (!dragging && Date.now() - lastUserInput > ECHO_IGNORE) setValue(data.size, false)
        })
      })

      scope.$on('VehicleFocusChanged', function () {
        lua('local e = rawget(_G, "vehicleSize") if e then e.requestState() end')
      })

      slider.value = String(scope.value)
      // load the game-engine side if needed (normally the modScript already did) and ask for the current size
      lua('if not rawget(_G, "vehicleSize") then setExtensionUnloadMode("vehicleSize", "manual") extensions.load("vehicleSize") end ' +
          'local e = rawget(_G, "vehicleSize") if e then e.requestState() end')
    }
  }
}])
