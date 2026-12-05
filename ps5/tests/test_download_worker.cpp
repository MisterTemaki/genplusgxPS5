// The helper's download loop with two lanes, covers and borders (frontend/fe_coverworker.cpp), against a fake HTTP client:
// the order files are fetched in, where they land, the 404 marker, the progress files, and the offline pause. Ported from
// Snes9x PS5 2.7's test (pull request #3 by thatboialex): here every file is in its system's folder ("MegaDrive/x.png").
// SPDX-License-Identifier: MIT

#include "fe_coverworker.h"
#include "fe_http.h"

#include "OrbisPaths.h"

#include <sys/stat.h>
#include <unistd.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

namespace
{
int g_failed = 0;
int g_checked = 0;
#define CHECK(cond, what)                                                                          \
	do                                                                                             \
	{                                                                                              \
		g_checked++;                                                                               \
		if (!(cond))                                                                               \
		{                                                                                          \
			g_failed++;                                                                            \
			printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, what);                                  \
		}                                                                                          \
	} while (0)

// Answers from a table: address -> status. 200 gives a PNG's first bytes, or a WebP for the addresses in `webp`
// (2.2.3: hasheous.org answers some covers so; 4 KiB, more than a libretro-thumbnails link could be).
struct FakeHttp : fe::HttpClient
{
	std::map<std::string, int> status;
	std::map<std::string, bool> webp;
	std::map<std::string, std::string> body; // an answer of these bytes instead (a small WebP, an error text, a link, nothing)
	std::vector<std::string> asked;
	bool offline = false;
	int Get(const std::string& url, std::vector<uint8_t>& out, size_t) override
	{
		asked.push_back(url);
		if (offline)
			return -1;
		const auto it = status.find(url);
		const int s = it == status.end() ? 200 : it->second;
		out.clear();
		if (body.count(url))
			out.assign(body[url].begin(), body[url].end());
		else if (s == 200 && webp.count(url))
		{
			out.assign(4096, 0);
			memcpy(out.data(), "RIFF", 4);
			memcpy(out.data() + 8, "WEBPVP8 ", 8);
		}
		else if (s == 200)
			out = {0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a, 'x', 'y'};
		return s;
	}
	bool Offline() const override { return offline; }
	void Term() override {}
};

std::string Read(const std::string& path)
{
	std::string out;
	if (FILE* f = fopen(path.c_str(), "rb"))
	{
		char buf[1024];
		size_t n;
		while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
			out.append(buf, n);
		fclose(f);
	}
	return out;
}

void Write(const std::string& path, const std::string& text)
{
	if (FILE* f = fopen(path.c_str(), "wb"))
	{
		fwrite(text.data(), 1, text.size(), f);
		fclose(f);
	}
}

bool Exists(const std::string& path)
{
	struct stat st = {};
	return stat(path.c_str(), &st) == 0;
}

// Steps until the worker has nothing to do (returns a wait), at most `max` rounds.
int Drain(fe::DownloadWorker& w, int max = 50)
{
	int rounds = 0;
	while (rounds < max && w.Step() == 0)
		rounds++;
	return rounds;
}
} // namespace

int main()
{
	char dir[] = "/tmp/download-worker-test-XXXXXX";
	if (!mkdtemp(dir))
	{
		perror("mkdtemp");
		return 2;
	}
	const std::string root = dir, covers = root + "/covers", borders = root + "/borders";
	mkdir(covers.c_str(), 0777);
	mkdir(borders.c_str(), 0777);
	setenv("GENPLUS_PS5_ROOT", dir, 1);

	// priority first (the border of the game being played, then the covers around the selection), then the rest
	Write(covers + "/wanted.txt", "MegaDrive/C1.png\thttp://h/c1\nGameGear/C2.png\thttp://h/c2\n");
	Write(covers + "/priority.txt", "GameGear/C2.png\thttp://h/c2\n");
	Write(borders + "/wanted.txt", "MegaDrive/B1 (USA).png\thttp://h/b1\nGameGear/B2 (USA).png\thttp://h/b2\n");
	Write(borders + "/priority.txt", "MegaDrive/B3 (USA).png\thttp://h/b3\n");
	auto http = std::make_unique<FakeHttp>();
	FakeHttp* fake = http.get();
	fe::DownloadWorker worker(std::move(http), covers, borders);
	const int rounds = Drain(worker);
	CHECK(rounds == 5, "five files fetched, then the worker waits");
	const std::vector<std::string> want = {"http://h/b3", "http://h/c2", "http://h/c1", "http://h/b1", "http://h/b2"};
	CHECK(fake->asked == want, "order: the playing game's border, covers around the selection, other covers, the library's borders");
	CHECK(Exists(borders + "/MegaDrive/B3 (USA).png") && Exists(borders + "/MegaDrive/B1 (USA).png") &&
			Exists(borders + "/GameGear/B2 (USA).png"),
		"borders land in borders/<system>/");
	CHECK(Exists(covers + "/MegaDrive/C1.png") && Exists(covers + "/GameGear/C2.png"), "covers land in covers/<system>/");
	CHECK(!Exists(covers + "/MegaDrive/B1 (USA).png") && !Exists(borders + "/MegaDrive/C1.png"), "and nowhere else");

	const fe::CoverProgress bp = fe::ReadBorderProgress(), cp = fe::ReadCoverProgress();
	CHECK(bp.valid && bp.left == 0 && bp.fetched == 3 && bp.state == "idle", "borders/progress.txt: nothing left, 3 fetched");
	CHECK(cp.valid && cp.left == 0 && cp.fetched == 2 && cp.state == "idle", "covers/progress.txt: nothing left, 2 fetched");

	// nothing is asked twice
	fake->asked.clear();
	CHECK(worker.Step() > 0 && fake->asked.empty(), "a file already there is not fetched again");

	// a 404: the marker holds the address, no second request
	Write(borders + "/priority.txt", "MegaDrive/Gone (USA).png\thttp://h/gone\n");
	fake->status["http://h/gone"] = 404;
	Drain(worker);
	CHECK(fake->asked.size() == 1 && Read(borders + "/MegaDrive/Gone (USA).missing") == "http://h/gone\n", "a 404 leaves <name>.missing with the address");
	fake->asked.clear();
	Write(borders + "/priority.txt", "MegaDrive/Gone (USA).png\thttp://h/gone\n# changed\n");
	Drain(worker);
	CHECK(fake->asked.empty(), "and the border is not asked for again");

	// 2.2.3: a cover the first address has only as WebP: the next address gives it (the shelf reads PNG and JPEG only)
	Write(covers + "/priority.txt", "MegaDrive/Kanzume.png\thttp://hasheous/k\thttp://tgdb/k\n");
	fake->webp["http://hasheous/k"] = true;
	fake->asked.clear();
	Drain(worker);
	CHECK((fake->asked == std::vector<std::string>{"http://hasheous/k", "http://tgdb/k"}) && Read(covers + "/MegaDrive/Kanzume.png").compare(0, 4, "\x89PNG") == 0 &&
			!Exists(covers + "/MegaDrive/Kanzume.missing"),
		"a WebP answer: the next address is asked, and its PNG is saved");
	fake->asked.clear();
	Write(covers + "/priority.txt", "MegaDrive/Kanzume.png\thttp://hasheous/k\thttp://tgdb/k\n# changed\n");
	Drain(worker);
	CHECK(fake->asked.empty(), "and it is not fetched again");
	// ... and when no address has a PNG or a JPEG: marked missing as a 404 is, not fetched again at every start
	Write(covers + "/priority.txt", "MegaDrive/OnlyWebp.png\thttp://hasheous/w\thttp://tgdb/w\n");
	fake->webp["http://hasheous/w"] = true;
	fake->status["http://tgdb/w"] = 404;
	fake->asked.clear();
	Drain(worker);
	CHECK(fake->asked.size() == 2 && Exists(covers + "/MegaDrive/OnlyWebp.missing") && !Exists(covers + "/MegaDrive/OnlyWebp.png"),
		"WebP, then a 404: <name>.missing, no file");
	Write(covers + "/priority.txt", "MegaDrive/WebpOnly.png\thttp://hasheous/x\n");
	fake->webp["http://hasheous/x"] = true;
	fake->asked.clear();
	Drain(worker);
	CHECK(fake->asked.size() == 1 && Read(covers + "/MegaDrive/WebpOnly.missing") == "http://hasheous/x\n" && !Exists(covers + "/MegaDrive/WebpOnly.png"),
		"a single address with only a WebP: <name>.missing with the address");
	fake->asked.clear();
	Write(covers + "/priority.txt", "MegaDrive/WebpOnly.png\thttp://hasheous/x\n# changed\n");
	Drain(worker);
	CHECK(fake->asked.empty(), "and it is not asked for again");
	// ... a WebP, then a server error: no marker (asked again later), as a 500 alone
	Write(covers + "/priority.txt", "MegaDrive/WebpSick.png\thttp://hasheous/s\thttp://tgdb/s\n");
	fake->webp["http://hasheous/s"] = true;
	fake->status["http://tgdb/s"] = 500;
	fake->asked.clear();
	Drain(worker);
	CHECK(fake->asked.size() == 2 && !Exists(covers + "/MegaDrive/WebpSick.missing") && !Exists(covers + "/MegaDrive/WebpSick.png"),
		"WebP, then a 500: no marker, no file");
	// ... a small WebP or an error text is no libretro-thumbnails link: not followed as a file name, the next address
	// is asked (before, the made-up name was asked for, and this fake answers any address it doesn't know with a PNG)
	const std::string small_webp("RIFF\x20\0\0\0WEBPVP8 \x14\0\0\0", 20);
	fake->body["http://hasheous/m"] = small_webp + std::string(40, '\x01');
	fake->body["http://tgdb/m"] = "{\"code\":403,\"status\":\"forbidden.png\"}\x01";
	Write(covers + "/priority.txt", "MegaDrive/SmallWebp.png\thttp://hasheous/m\thttp://tgdb/m\thttp://h/m\n");
	fake->asked.clear();
	Drain(worker);
	CHECK((fake->asked == std::vector<std::string>{"http://hasheous/m", "http://tgdb/m", "http://h/m"}) &&
			Read(covers + "/MegaDrive/SmallWebp.png").compare(0, 4, "\x89PNG") == 0,
		"a small WebP and a binary error text: no link followed, each address asked once, the third one's PNG saved");
	fake->body["http://hasheous/j"] = "{\"error\":\"not found\"}";
	fake->status["http://tgdb/j"] = 404;
	Write(covers + "/priority.txt", "MegaDrive/JsonErr.png\thttp://hasheous/j\thttp://tgdb/j\n");
	fake->asked.clear();
	Drain(worker);
	CHECK(fake->asked.size() == 2 && Exists(covers + "/MegaDrive/JsonErr.missing"),
		"a JSON error text (no .png or .jpg name): not followed, then a 404: <name>.missing");
	// ... a real link (a printable name ending in .png) is still followed, in the same folder
	fake->body["http://lr/Named_Boxarts/Alias%20(USA).png"] = "Alias (Europe).png\n";
	Write(covers + "/priority.txt", "MegaDrive/Alias (USA).png\thttp://lr/Named_Boxarts/Alias%20(USA).png\n");
	fake->asked.clear();
	Drain(worker);
	CHECK(fake->asked.size() == 2 && fake->asked[1] == "http://lr/Named_Boxarts/Alias%20%28Europe%29.png" &&
			Read(covers + "/MegaDrive/Alias (USA).png").compare(0, 4, "\x89PNG") == 0,
		"a link's name is followed in its folder and the real file saved");
	// ... an empty answer is a glitch: the next address is asked, but with no image anywhere no marker (asked again later)
	fake->body["http://hasheous/e"] = "";
	fake->status["http://tgdb/e"] = 404;
	Write(covers + "/priority.txt", "MegaDrive/Empty.png\thttp://hasheous/e\thttp://tgdb/e\n");
	fake->asked.clear();
	Drain(worker);
	CHECK(fake->asked.size() == 2 && !Exists(covers + "/MegaDrive/Empty.missing") && !Exists(covers + "/MegaDrive/Empty.png"),
		"an empty answer, then a 404: no marker, no file");
	fake->body["http://hasheous/f"] = "";
	Write(covers + "/priority.txt", "MegaDrive/EmptyThenPng.png\thttp://hasheous/f\thttp://tgdb/f\n");
	fake->asked.clear();
	Drain(worker);
	CHECK(fake->asked.size() == 2 && Read(covers + "/MegaDrive/EmptyThenPng.png").compare(0, 4, "\x89PNG") == 0,
		"an empty answer, then a PNG: saved");

	// a server error: tried once, not again within ten minutes, no marker
	Write(borders + "/priority.txt", "MegaDrive/Sick (USA).png\thttp://h/sick\n");
	fake->status["http://h/sick"] = 500;
	fake->asked.clear();
	Drain(worker);
	CHECK(fake->asked.size() == 1 && !Exists(borders + "/MegaDrive/Sick (USA).missing") && !Exists(borders + "/MegaDrive/Sick (USA).png"), "a 500 leaves nothing");
	fake->asked.clear();
	worker.Step();
	CHECK(fake->asked.empty(), "and is not retried at once");

	// offline: a pause, nothing marked, the file comes later
	Write(borders + "/priority.txt", "MegaDrive/Late (USA).png\thttp://h/late\n");
	fake->offline = true;
	fake->asked.clear();
	worker.Step();
	CHECK(fake->asked.size() == 1 && !Exists(borders + "/MegaDrive/Late (USA).missing"), "offline: asked once, no 404 marker");
	CHECK(worker.Step() >= 500 && fake->asked.size() == 1, "and the worker pauses instead of asking again");
	CHECK(fe::ReadBorderProgress().state == "offline", "borders/progress.txt says offline");

	// names that could leave the folder are refused by the list parser
	Write(borders + "/priority.txt", "../escape.png\thttp://h/e\n");
	Write(borders + "/wanted.txt", "sub/dir.png\thttp://h/s\nMegaDrive/../x.png\thttp://h/x\nplain.png\thttp://h/p\n");
	fake->offline = false;
	fake->asked.clear();
	for (int i = 0; i < 3; i++)
		worker.Step();
	CHECK(fake->asked.empty() && !Exists(root + "/escape.png"), "a name with a folder part is never fetched or written");

	if (FILE* p = popen((std::string("rm -rf '") + dir + "'").c_str(), "r"))
		pclose(p);
	printf("%d checks, %d failed\n", g_checked, g_failed);
	return g_failed ? 1 : 0;
}
