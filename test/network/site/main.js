const version = 'version 1';

export function show() {
    document.querySelector('#version').textContent = version;
}

show();
import.meta.hot?.accept((module) => module?.show());
