// Which piece this page is: `la` (the Stahl House, index.html) or `schiphol` (the control
// tower, schiphol.html). The page says so on its <html data-scene="…">; everything that
// differs between the two is in the configuration (config.js, config.schiphol.js) or in a
// module of its own (house.js / tower.js, aircraft.js + helicopters.js / airport.js).
export const SCENE = (typeof document !== 'undefined' && document.documentElement.dataset.scene) || 'la';
