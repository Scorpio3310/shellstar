// BenchBuy: a small single-page shop for trying the browser that agents drive in Shellstar.
// Plain JavaScript and no build step. Every view is drawn from the path, so a reload shows the same page.
'use strict';

const shipping = {
    standard: { label: 'Standard', cost: 0, letter: 'S' },
    express: { label: 'Express', cost: 600, letter: 'X' },
    pickup: { label: 'Pick Up in Store', cost: 0, letter: 'P' },
};
// The bench's test account. tasks.md gives it to the harness.
const account = { email: 'ada@example.test', password: 'lovelace-1815', name: 'Ada Lovelace' };
const keys = { cart: 'benchbuy.cart', user: 'benchbuy.user', order: 'benchbuy.order' };

const main = document.getElementById('main');
const notice = document.getElementById('notice');
let products = null;
let drawn = 0;

function esc(value) {
    return String(value).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
}
function euro(cents) { return '€' + (cents / 100).toFixed(2); }
function plural(n, word) { return `${n} ${word}${n === 1 ? '' : 's'}`; }
function read(key, fallback) {
    try { return JSON.parse(localStorage.getItem(key)) ?? fallback; } catch { return fallback; }
}
function write(key, value) { localStorage.setItem(key, JSON.stringify(value)); }
function say(text) { notice.textContent = text; }

// Tells the bench's server what was done here, so that whoever runs the bench can check it in its log.
function report(name, detail = '') {
    fetch('/__bench/event', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name, detail }),
        keepalive: true,
    }).catch(() => {});
}

// The products come from the server a little late, as they would from an API.
async function loadProducts() {
    if (!products) {
        const response = await fetch('/data/products.json?delay=400');
        products = await response.json();
    }
    return products;
}

function cart() { return read(keys.cart, {}); }
function count(items = cart()) { return Object.values(items).reduce((sum, n) => sum + n, 0); }
function total(list, items) { return list.reduce((sum, p) => sum + p.price * (items[p.id] ?? 0), 0); }
function setCart(items) {
    for (const id of Object.keys(items)) if (!items[id]) delete items[id];
    write(keys.cart, items);
    header();
}
function user() { return read(keys.user, null); }

function header() {
    document.getElementById('cart-link').textContent = `Cart (${count()})`;
    const sign = document.getElementById('sign-link');
    sign.textContent = user() ? 'Sign Out' : 'Sign In';
    sign.setAttribute('href', user() ? '/logout' : '/login');
    const here = location.pathname.replace(/^(\/[^/]*).*/, '$1');
    for (const link of document.querySelectorAll('nav a')) {
        if (link.getAttribute('href') === here) link.setAttribute('aria-current', 'page');
        else link.removeAttribute('aria-current');
    }
}

function add(id) {
    const items = cart();
    items[id] = Math.min((items[id] ?? 0) + 1, 9);
    setCart(items);
    const product = products.find(p => p.id === id);
    say(`${product.name} added to the cart. The cart has ${plural(count(items), 'item')}.`);
    report('cart-add', `${id} now ${items[id]}`);
}

// Draws a view, unless the person or the agent has gone on to another one meanwhile.
function show(ticket, title, html) {
    if (ticket !== drawn) return false;
    document.title = title ? `${title} · BenchBuy` : 'BenchBuy';
    main.innerHTML = html;
    window.scrollTo(0, 0);
    return true;
}

function emptyCart(ticket, title) {
    return show(ticket, title, `<h1>${title}</h1>
        <p>Your cart is empty. <a href="/products" data-route>See the products</a>.</p>`);
}

function home(ticket) {
    if (!show(ticket, '', `
        <h1>BenchBuy</h1>
        <p class="lead">Six things for a desk, and a lab for trying the browser.</p>
        <div class="tiles">
            <a class="tile" href="/products" data-route><strong>Products</strong><span>Lamps, mugs and more.</span></a>
            <a class="tile" href="/lab" data-route><strong>Lab</strong><span>A slow report, a failing check and a help panel.</span></a>
            <div class="tile" id="whats-new"><strong>What's New</strong><span>Click for this week's note.</span></div>
        </div>`)) return;
    // A div with a pointer cursor and no role, the way many single-page apps make their buttons.
    document.getElementById('whats-new').addEventListener('click', () => {
        say('This week: the Desk Plant is back in stock.');
        report('whats-new');
    });
}

async function productList(ticket) {
    show(ticket, 'Products', '<h1>Products</h1><p aria-busy="true">Loading the products…</p>');
    const list = await loadProducts();
    if (!show(ticket, 'Products', `
        <h1>Products</h1>
        <ul class="grid">${list.map(p => `
            <li class="card">
                <h2><a href="/products/${p.id}" data-route>${esc(p.name)}</a></h2>
                <p>${esc(p.summary)}</p>
                <p class="price">${euro(p.price)}</p>
                <button type="button" data-add="${p.id}" aria-label="Add ${esc(p.name)} to Cart">Add to Cart</button>
            </li>`).join('')}
        </ul>`)) return;
    for (const button of main.querySelectorAll('[data-add]')) {
        button.addEventListener('click', () => add(button.dataset.add));
    }
}

async function productPage(ticket, id) {
    const list = await loadProducts();
    const product = list.find(p => p.id === id);
    if (!product) {
        show(ticket, 'Not Found', '<h1>No such product</h1><p><a href="/products" data-route>All products</a></p>');
        return;
    }
    const reviews = product.reviews.length
        ? `<ul class="reviews">${product.reviews.map(r => `
            <li>
                <p class="stars">${'★'.repeat(r.stars)}${'☆'.repeat(5 - r.stars)} <span class="sr">${r.stars} of 5 stars</span></p>
                <p>${esc(r.text)}</p>
                <p class="author">${esc(r.author)}</p>
            </li>`).join('')}</ul>`
        : '<p>No reviews yet.</p>';
    if (!show(ticket, product.name, `
        <p><a href="/products" data-route>← All products</a></p>
        <h1>${esc(product.name)}</h1>
        <p>${esc(product.summary)}</p>
        <p class="price">${euro(product.price)}</p>
        <button type="button" id="add">Add to Cart</button>
        <section aria-labelledby="reviews-title">
            <h2 id="reviews-title">Reviews</h2>
            ${reviews}
        </section>`)) return;
    document.getElementById('add').addEventListener('click', () => add(product.id));
    report('product', id);
}

async function cartPage(ticket) {
    const list = await loadProducts();
    const items = cart();
    const lines = list.filter(p => items[p.id]);
    if (!lines.length) return emptyCart(ticket, 'Cart');
    if (!show(ticket, 'Cart', `
        <h1>Cart</h1>
        <table class="cart">
            <thead><tr><th scope="col">Product</th><th scope="col">Price</th><th scope="col">Quantity</th>
                <th scope="col">Amount</th><th scope="col"><span class="sr">Remove</span></th></tr></thead>
            <tbody>${lines.map(p => `
                <tr>
                    <th scope="row">${esc(p.name)}</th>
                    <td>${euro(p.price)}</td>
                    <td><input type="number" min="0" max="9" value="${items[p.id]}" data-quantity="${p.id}"
                        aria-label="Quantity of ${esc(p.name)}"></td>
                    <td data-amount="${p.id}">${euro(p.price * items[p.id])}</td>
                    <td><button type="button" data-remove="${p.id}" aria-label="Remove ${esc(p.name)}">Remove</button></td>
                </tr>`).join('')}
            </tbody>
        </table>
        <p class="total">Total: <strong id="total">${euro(total(list, items))}</strong></p>
        <p class="actions"><a class="button" href="/checkout" data-route>Check Out</a>
            <span class="link-button" id="clear">Clear Cart</span></p>`)) return;

    for (const input of main.querySelectorAll('[data-quantity]')) {
        input.addEventListener('input', () => {
            const n = Number.parseInt(input.value, 10);
            if (!Number.isInteger(n) || n < 0 || n > 9) return;
            const now = cart();
            now[input.dataset.quantity] = n;
            setCart(now);
            const product = list.find(p => p.id === input.dataset.quantity);
            main.querySelector(`[data-amount="${product.id}"]`).textContent = euro(product.price * n);
            document.getElementById('total').textContent = euro(total(list, cart()));
            report('cart-quantity', `${product.id} now ${n}`);
        });
        input.addEventListener('change', () => { if (input.value === '0') render(); });
    }
    for (const button of main.querySelectorAll('[data-remove]')) {
        button.addEventListener('click', () => {
            const now = cart();
            delete now[button.dataset.remove];
            setCart(now);
            report('cart-remove', button.dataset.remove);
            render();
        });
    }
    // Not a button, on purpose: a span with a pointer cursor.
    document.getElementById('clear').addEventListener('click', () => {
        setCart({});
        report('cart-clear');
        render().then(() => say('The cart is empty now.'));
    });
}

async function checkoutPage(ticket) {
    const list = await loadProducts();
    const items = cart();
    const subtotal = total(list, items);
    if (!subtotal) return emptyCart(ticket, 'Checkout');
    if (!show(ticket, 'Checkout', `
        <h1>Checkout</h1>
        <p>${plural(count(items), 'item')} for ${euro(subtotal)}.</p>
        <form id="checkout" novalidate>
            <p class="field"><label for="shipping">Shipping</label>
                <select id="shipping" name="shipping">
                    <option value="standard">Standard — free</option>
                    <option value="express">Express — €6.00</option>
                    <option value="pickup">Pick Up in Store — free</option>
                </select></p>
            <p class="field"><label for="deliver-on">Deliver on (optional)</label>
                <input type="date" id="deliver-on" name="deliver-on"></p>
            <p class="check"><input type="checkbox" id="terms" name="terms">
                <label for="terms">I accept the terms of sale</label></p>
            <p class="error" id="checkout-error" role="alert"></p>
            <p class="total">To pay: <strong id="to-pay">${euro(subtotal)}</strong></p>
            <button type="submit">Place Order</button>
        </form>
        <dialog id="confirm" aria-labelledby="confirm-title">
            <h2 id="confirm-title">Place this order?</h2>
            <p id="confirm-text"></p>
            <form method="dialog" class="actions">
                <button value="cancel">Cancel</button>
                <button value="confirm">Confirm Order</button>
            </form>
        </dialog>`)) return;

    const form = document.getElementById('checkout');
    const select = document.getElementById('shipping');
    const date = document.getElementById('deliver-on');
    const terms = document.getElementById('terms');
    const error = document.getElementById('checkout-error');
    const dialog = document.getElementById('confirm');
    const cost = () => subtotal + shipping[select.value].cost;

    select.addEventListener('change', () => {
        document.getElementById('to-pay').textContent = euro(cost());
        report('shipping', select.value);
    });
    terms.addEventListener('change', () => { if (terms.checked) { error.textContent = ''; terms.removeAttribute('aria-invalid'); } });
    form.addEventListener('submit', event => {
        event.preventDefault();
        if (!terms.checked) {
            error.textContent = 'Accept the terms of sale to place the order.';
            terms.setAttribute('aria-invalid', 'true');
            report('checkout-refused', 'terms not accepted');
            return;
        }
        document.getElementById('confirm-text').textContent =
            `You pay ${euro(cost())} with ${shipping[select.value].label} shipping.`;
        dialog.returnValue = '';
        dialog.showModal();
        report('confirm-shown', select.value);
    });
    dialog.addEventListener('close', () => {
        if (dialog.returnValue !== 'confirm') {
            say('The order was not placed.');
            report('confirm-cancelled');
            return;
        }
        const option = shipping[select.value];
        const number = `BB-${cost()}-${option.letter}`;
        write(keys.order, { number, total: cost(), shipping: option.label, date: date.value });
        setCart({});
        report('order-placed', number);
        go('/order');
    });
}

function orderPage(ticket) {
    const order = read(keys.order, null);
    if (!order) {
        show(ticket, 'Order', '<h1>No order yet</h1><p><a href="/products" data-route>See the products</a>.</p>');
        return;
    }
    show(ticket, 'Order Placed', `
        <h1>Thank you</h1>
        <p>Your order number is <strong id="order-number">${esc(order.number)}</strong>.</p>
        <p>You paid ${euro(order.total)} with ${esc(order.shipping)} shipping${order.date ? `, to arrive on ${esc(order.date)}` : ''}.</p>
        <p><a href="/products" data-route>Back to the products</a></p>`);
}

function loginPage(ticket) {
    if (!show(ticket, 'Sign In', `
        <h1>Sign In</h1>
        <form id="login" novalidate>
            <p class="field"><label for="email">Email</label>
                <input type="email" id="email" name="email" autocomplete="username" aria-describedby="email-error">
                <span class="error" id="email-error"></span></p>
            <p class="field"><label for="password">Password</label>
                <input type="password" id="password" name="password" autocomplete="current-password" aria-describedby="password-error">
                <span class="error" id="password-error"></span></p>
            <p class="check"><input type="checkbox" id="remember" name="remember">
                <label for="remember">Keep me signed in</label></p>
            <p class="error" id="login-error" role="alert"></p>
            <button type="submit" id="sign-in">Sign In</button>
        </form>`)) return;

    const form = document.getElementById('login');
    const email = document.getElementById('email');
    const password = document.getElementById('password');
    const formError = document.getElementById('login-error');
    const mark = (field, problem) => {
        document.getElementById(`${field.id}-error`).textContent = problem;
        if (problem) field.setAttribute('aria-invalid', 'true'); else field.removeAttribute('aria-invalid');
    };
    for (const field of [email, password]) field.addEventListener('input', () => mark(field, ''));

    form.addEventListener('submit', event => {
        event.preventDefault();
        const address = email.value.trim();
        let emailProblem = '';
        if (!address) emailProblem = 'Enter your email address.';
        else if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)) emailProblem = 'Enter an email address like name@example.test.';
        const passwordProblem = password.value ? '' : 'Enter your password.';
        mark(email, emailProblem);
        mark(password, passwordProblem);
        formError.textContent = '';
        if (emailProblem || passwordProblem) {
            (emailProblem ? email : password).focus();
            report('login-failed', emailProblem || passwordProblem);
            return;
        }
        const button = document.getElementById('sign-in');
        button.disabled = true;
        button.textContent = 'Signing In…';
        // A moment's wait, as a real sign-in has.
        setTimeout(() => {
            if (!form.isConnected) return;
            if (address.toLowerCase() !== account.email || password.value !== account.password) {
                button.disabled = false;
                button.textContent = 'Sign In';
                formError.textContent = 'The email or password is not right.';
                report('login-failed', 'wrong email or password');
                return;
            }
            write(keys.user, { email: account.email, name: account.name });
            report('login-ok', account.email);
            go('/account');
        }, 700);
    });
}

function logout(ticket) {
    localStorage.removeItem(keys.user);
    report('logout');
    history.replaceState(null, '', '/');
    header();
    home(ticket);
    say('You are signed out.');
}

function accountPage(ticket) {
    const who = user();
    if (!show(ticket, 'Account', `
        <h1>Account</h1>
        ${who
            ? `<p id="signed-in">Signed in as ${esc(who.name)} (${esc(who.email)}).</p>
               <button type="button" id="sign-out">Sign Out</button>`
            : '<p>You are not signed in. <a href="/login" data-route>Sign in</a></p>'}
        <bench-newsletter></bench-newsletter>`)) return;
    document.getElementById('sign-out')?.addEventListener('click', () => go('/logout'));
}

function labPage(ticket) {
    if (!show(ticket, 'Lab', `
        <h1>Lab</h1>
        <section class="panel" aria-labelledby="report-title">
            <h2 id="report-title">Report</h2>
            <p>The report takes a few seconds to prepare.</p>
            <button type="button" id="start-report">Start Report</button>
            <div id="report-area" aria-live="polite"></div>
        </section>
        <section class="panel" aria-labelledby="diagnostics-title">
            <h2 id="diagnostics-title">Diagnostics</h2>
            <p>Checks the shop's seven sensors.</p>
            <button type="button" id="diagnostics">Run Diagnostics</button>
            <p id="diagnostics-result" aria-live="polite"></p>
        </section>
        <section class="panel" aria-labelledby="help-title">
            <h2 id="help-title">Help</h2>
            <iframe src="/help.html" title="Help Center" class="help"></iframe>
        </section>`)) return;

    const start = document.getElementById('start-report');
    const area = document.getElementById('report-area');
    start.addEventListener('click', () => {
        start.disabled = true;
        area.innerHTML = '<p>Preparing the report…</p>';
        report('report-started');
        // The code is not in the page until the report is ready.
        setTimeout(() => {
            if (!area.isConnected) return;
            area.innerHTML = '<p id="report-code">Report ready: <strong>RPT-3141</strong></p>';
            start.disabled = false;
            report('report-ready', 'RPT-3141');
        }, 4000);
    });

    const result = document.getElementById('diagnostics-result');
    document.getElementById('diagnostics').addEventListener('click', () => {
        result.textContent = 'Running…';
        report('diagnostics-run');
        setTimeout(() => {
            console.warn('Diagnostics: 6 of 7 sensors answered.');
            console.error('Diagnostics failed: sensor 7 did not answer (E_SENSOR_7)');
            result.textContent = 'Diagnostics failed.';
            // An uncaught error too, which the console lists as a page error.
            setTimeout(() => { throw new Error('Diagnostics stopped (E_SENSOR_7)'); }, 0);
        }, 300);
    });
}

function reset(ticket) {
    for (const key of Object.values(keys)) localStorage.removeItem(key);
    sessionStorage.clear();
    report('reset');
    history.replaceState(null, '', '/');
    header();
    home(ticket);
    say('The bench was reset: the cart is empty and nobody is signed in.');
}

// A widget in an open shadow root, as design systems build them.
class BenchNewsletter extends HTMLElement {
    connectedCallback() {
        if (this.shadowRoot) return;
        const root = this.attachShadow({ mode: 'open' });
        root.innerHTML = `
            <style>
                :host { display: block; margin-top: 24px; }
                .box { border: 1px solid var(--line); border-radius: 12px; padding: 16px 20px; background: var(--card); max-width: 420px; }
                h2 { margin: 0 0 4px; font-size: 1.1rem; }
                p { margin: 8px 0; }
                button { font: inherit; }
                [role="switch"] { display: inline-flex; align-items: center; gap: 10px; border: 0; background: none; color: inherit; padding: 4px 0; cursor: pointer; }
                .knob { width: 36px; height: 20px; border-radius: 10px; background: var(--line); position: relative; transition: background 0.15s; }
                .knob::after { content: ""; position: absolute; top: 2px; left: 2px; width: 16px; height: 16px; border-radius: 50%; background: #fff; transition: left 0.15s; }
                [aria-checked="true"] .knob { background: var(--accent); }
                [aria-checked="true"] .knob::after { left: 18px; }
                .save { margin-top: 8px; padding: 6px 16px; border-radius: 8px; border: 0; background: var(--accent); color: var(--accent-fg); cursor: pointer; }
                [role="status"] { color: var(--ok); min-height: 1.5em; }
            </style>
            <div class="box">
                <h2>Newsletter</h2>
                <p>Choose what we send you.</p>
                <p><button type="button" role="switch" aria-checked="false" id="digest"><span class="knob" aria-hidden="true"></span>Weekly Digest</button></p>
                <p><label><input type="checkbox" id="news"> Product News</label></p>
                <button type="button" class="save" id="save">Save</button>
                <p role="status" id="status"></p>
            </div>`;
        const digest = root.getElementById('digest');
        const news = root.getElementById('news');
        const status = root.getElementById('status');
        digest.addEventListener('click', () => {
            digest.setAttribute('aria-checked', String(digest.getAttribute('aria-checked') !== 'true'));
            status.textContent = '';
        });
        news.addEventListener('change', () => { status.textContent = ''; });
        root.getElementById('save').addEventListener('click', () => {
            const on = digest.getAttribute('aria-checked') === 'true';
            const code = `ND-${on ? 1 : 0}${news.checked ? 1 : 0}`;
            status.textContent = `Saved. Weekly Digest ${on ? 'on' : 'off'}, Product News ${news.checked ? 'on' : 'off'}. Confirmation ${code}.`;
            report('newsletter-saved', code);
        });
    }
}
customElements.define('bench-newsletter', BenchNewsletter);

const routes = [
    [/^\/$/, home],
    [/^\/products$/, productList],
    [/^\/products\/([a-z]+)$/, productPage],
    [/^\/cart$/, cartPage],
    [/^\/checkout$/, checkoutPage],
    [/^\/order$/, orderPage],
    [/^\/login$/, loginPage],
    [/^\/logout$/, logout],
    [/^\/account$/, accountPage],
    [/^\/lab$/, labPage],
    [/^\/reset$/, reset],
];

async function render() {
    const ticket = ++drawn;
    const path = location.pathname.replace(/\/+$/, '') || '/';
    say('');
    header();
    report('route', path);
    for (const [pattern, view] of routes) {
        const match = path.match(pattern);
        if (match) return view(ticket, ...match.slice(1));
    }
    show(ticket, 'Not Found', `<h1>Page not found</h1>
        <p>Nothing lives at ${esc(path)}. <a href="/" data-route>Go to the home page</a>.</p>`);
}

function go(path) {
    history.pushState(null, '', path);
    return render();
}

// Links of the shop change the view without loading a page: a client-side route change.
document.addEventListener('click', event => {
    const link = event.target.closest?.('a[data-route]');
    if (!link || event.defaultPrevented || event.button !== 0) return;
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    const path = new URL(link.href).pathname;
    if (path === location.pathname) render(); else go(path);
});
window.addEventListener('popstate', render);
render();
