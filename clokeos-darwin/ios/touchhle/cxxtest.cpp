// Bauen mit clang -arch armv7 --target=arm-apple-ios3.0 -std=gnu++98 gegen die Header, die libstdcxx.sh erzeugt; Lauf: touchHLE --headless Cxx.app
// Prüfprogramm für libgcc_s/libstdc++: Ausnahmen, Ströme, Zeichenketten, RTTI, 64-Bit-Rechnen, Threads
#include <string>
#include <sstream>
#include <iostream>
#include <iomanip>
#include <map>
#include <vector>
#include <list>
#include <algorithm>
#include <stdexcept>
#include <typeinfo>
#include <stdio.h>
#include <pthread.h>
static int bad, n;
#define T(x) do { bool ok = (x); n++; if (!ok) bad++; fprintf(stderr, "%s %s\n", ok ? "ok  " : "FAIL", #x); } while (0)
struct A { virtual ~A() {} virtual int f() { return 1; } };
struct B : A { int f() { return 2; } };
struct C : A {};
static int freed; struct Guard { ~Guard() { freed++; } };
static void thrower(int k) { Guard g; if (k == 1) throw std::out_of_range("weg"); if (k == 2) throw 42; if (k == 3) throw B(); std::vector<int> v(3); v.at(7) = 1; }
static int catcher(int k) { try { thrower(k); } catch (std::exception &e) { return std::string(e.what()).size(); } catch (int i) { return i; } catch (A &a) { return a.f() * 100; } return -1; }
static int again() { try { try { thrower(2); } catch (...) { throw; } } catch (int i) { return i + 1; } return 0; }
static void *thr(void *) { return (void *)(long)catcher(2); }
int main(int argc, char **argv) {
  if (argc > 1) { int k = argv[1][0] - '0'; fprintf(stderr, "Schritt %d\n", k);
    if (k < 5) { int r = catcher(k); fprintf(stderr, "= %d\n", r); }
    if (k == 5) { std::string a("hallo"); fprintf(stderr, "a %s\n", a.c_str()); a += "welt"; fprintf(stderr, "b %s\n", a.c_str()); }
    if (k == 6) { std::string *a = new std::string("hallo"); fprintf(stderr, "neu\n"); std::string b(*a); fprintf(stderr, "kopie\n"); delete a; fprintf(stderr, "weg\n"); }
    if (k == 7) { std::out_of_range e("weg"); fprintf(stderr, "%s\n", e.what()); }
    return 0; }
  T(catcher(1) == 3); T(catcher(2) == 42); T(catcher(3) == 200); T(catcher(4) > 5); T(again() == 43); T(freed == 5);
  std::string s("hallo"); s += " welt"; s.insert(0, "<<"); s.append(300, 'x'); T(s.size() == 312); T(s.find("welt") == 8); T(s.substr(2, 5) == "hallo"); T(s.compare("a") < 0);
  std::ostringstream o; o << std::setw(6) << std::setfill('0') << 42 << ' ' << std::hex << 255 << ' ' << std::fixed << std::setprecision(3) << 3.14159 << ' ' << true; T(o.str() == "000042 ff 3.142 1");
  std::istringstream i("12 3.5 wort 9000000000"); int a; double d; std::string w; long long l; i >> a >> d >> w >> l; T(a == 12 && d == 3.5 && w == "wort" && l == 9000000000LL);
  std::map<std::string, int> m; for (int k = 0; k < 200; k++) { std::ostringstream q; q << "k" << k; m[q.str()] = k; } T(m.size() == 200 && m["k77"] == 77); m.erase("k77"); T(m.find("k77") == m.end());
  std::vector<int> v; for (int k = 0; k < 1000; k++) v.push_back((k * 7919) % 1000); std::sort(v.begin(), v.end()); T(v[0] == 0 && v[999] == 999);
  std::list<int> li(v.begin(), v.end()); li.reverse(); T(li.front() == 999);
  A *p = new B; T(dynamic_cast<B *>(p) != 0); T(dynamic_cast<C *>(p) == 0); T(std::string(typeid(*p).name()) == "1B"); delete p;
  volatile long long x = 123456789012345LL, y = 9871; volatile unsigned long long ux = 0xfedcba9876543210ULL; T(x / y == 12507019452LL && x % y == 1653LL); T(ux / 1000003u == 18364703450382ULL); T((x << 5) >> 7 == x / 4);
  volatile double dd = 1e15; volatile float ff = 2.5f; T((long long)dd == 1000000000000000LL); T((double)x == 123456789012345.0); T((unsigned)(ff * 4) == 10u);
  pthread_t t; void *r = 0; pthread_create(&t, 0, thr, 0); pthread_join(t, &r); T((long)r == 42);
  std::cout << "cout " << 7 << " " << 1.5 << std::endl; std::cerr << "cerr" << std::endl;
  printf("cxx: %d/%d ok\n", n - bad, n); return bad != 0;
}
