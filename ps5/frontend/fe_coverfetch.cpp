// Genesis Plus GX PS5: downloading covers (fe_coverfetch.h).
// SPDX-License-Identifier: MIT

#include "fe_coverfetch.h"

#include "OrbisPaths.h"

#include <cstdio>
#include <cstring>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

namespace fe
{
bool IsImage(const std::vector<uint8_t>& d)
{
	return (d.size() > 8 && d[0] == 0x89 && d[1] == 'P' && d[2] == 'N' && d[3] == 'G') ||
		   (d.size() > 3 && d[0] == 0xFF && d[1] == 0xD8);
}

bool WriteFileAtomicTo(const std::string& path, const std::vector<uint8_t>& data)
{
	// 2.4.0: the temporary file is this helper's own: an older helper still running (on its own port, until the console
	// restarts) reads the same lists, and the same <file>.part written by both could end up as the file, cut short
	const std::string tmp = path + "." + std::to_string(getpid()) + ".part";
	FILE* f = fopen(tmp.c_str(), "wb");
	if (!f)
		return false;
	bool ok = data.empty() || fwrite(data.data(), 1, data.size(), f) == data.size(); // an empty list is a valid file
	ok = fflush(f) == 0 && ok;
	ok = fsync(fileno(f)) == 0 && ok;
	ok = fclose(f) == 0 && ok;
	if (!ok || rename(tmp.c_str(), path.c_str()) != 0)
	{
		unlink(tmp.c_str());
		return false;
	}
	return true;
}

namespace
{
// The file name a libretro-thumbnails git symlink holds ("Donkey Kong Country (USA).png"), or "" when the answer
// isn't one: more than 512 bytes, a byte that isn't printable text, or a name not ending in .png or .jpg
// (2.2.3: a small WebP, or a JSON or text error from another address, is no link to follow).
std::string LinkTarget(const std::vector<uint8_t>& data)
{
	if (data.empty() || data.size() > 512)
		return "";
	std::string target(data.begin(), data.end());
	while (!target.empty() && (target.back() == '\n' || target.back() == '\r' || target.back() == ' '))
		target.pop_back();
	for (const char c : target)
		if (static_cast<unsigned char>(c) < 0x20 || c == 0x7f)
			return "";
	const size_t slash = target.find_last_of('/');
	if (slash != std::string::npos)
		target = target.substr(slash + 1);
	auto ends = [&](const char* ext) {
		const size_t n = strlen(ext);
		return target.size() > n && strcasecmp(target.c_str() + target.size() - n, ext) == 0;
	};
	return ends(".png") || ends(".jpg") ? target : "";
}

int FetchOne(HttpClient& http, std::string url, const std::string& label, std::vector<uint8_t>& data)
{
	int status = http.Get(url, data);
	// libretro-thumbnails keeps many variants as git symlinks: the "image" is then the name of the real
	// file ("Donkey Kong Country (USA).png"), which sits in the same folder. Follow up to two of them.
	for (int hop = 0; hop < 2 && status == 200 && !IsImage(data); hop++)
	{
		const std::string target = LinkTarget(data);
		if (target.empty())
			break;
		const size_t dir_end = url.find_last_of('/');
		url = url.substr(0, dir_end + 1) + UrlEncode(target);
		OrbisLog("[covers] %s is a link to %s", label.c_str(), target.c_str());
		status = http.Get(url, data);
	}
	if (status == 200 && !IsImage(data))
		status = -3; // not an image
	return status;
}
} // namespace

int FetchCoverUrl(HttpClient& http, std::string urls, const std::string& label, std::vector<uint8_t>& data)
{
	// several addresses, tab-separated (CoverUrlFor): the first that has an image; 404 only when none has.
	// 2.2.3: an answer that isn't a PNG or a JPEG (hasheous.org sends some covers as WebP, which the shelf can't read)
	// counts as "not there": the next address is asked, and when none has an image the cover is a 404, marked missing
	// like one (before, such an answer stopped the search and was fetched again at every start). An empty answer is
	// a glitch, not "not there": the next address is asked too, but when none has an image it is a failure (-1, asked
	// again later, no marker).
	int status = -1;
	bool glitch = false;
	size_t start = 0;
	while (start <= urls.size())
	{
		size_t end = urls.find('\t', start);
		if (end == std::string::npos)
			end = urls.size();
		const std::string url = urls.substr(start, end - start);
		start = end + 1;
		if (url.empty())
			continue;
		status = FetchOne(http, url, label, data);
		if (status == -3)
		{
			const bool more = start < urls.size() && urls.find_first_not_of('\t', start) != std::string::npos;
			const bool webp = data.size() >= 12 && memcmp(data.data(), "RIFF", 4) == 0 && memcmp(data.data() + 8, "WEBP", 4) == 0;
			glitch = glitch || data.empty();
			OrbisLog("[covers] %s: %s is not a PNG or JPEG (%s, %zu bytes)%s", label.c_str(), url.c_str(),
				data.empty() ? "an empty answer" : webp ? "WebP" : "another format", data.size(), more ? ": the next address" : "");
			data.clear();
			continue;
		}
		if (status != 404)
			return status; // an image, or a failure that isn't "not there" (offline...): no use asking further
	}
	if (glitch)
		return -1;
	return status == -3 ? 404 : status;
}

bool SafeCoverFile(const std::string& f)
{
	// "<system folder>/<name>.png": one of the systems' folders (fe_games.cpp's kSystems), then a name with no
	// folder part, so no way out of the covers folder
	static const char* const kFolders[] = {"MegaDrive", "SegaCD", "MasterSystem", "GameGear", "SG1000", "32X"};
	const size_t slash = f.find('/');
	if (slash == std::string::npos || f.find('\0') != std::string::npos)
		return false;
	bool known = false;
	for (const char* folder : kFolders)
		known = known || (strlen(folder) == slash && f.compare(0, slash, folder) == 0);
	const std::string name = f.substr(slash + 1);
	// under 240 bytes, so the temporary name (WriteFileAtomicTo's ".<pid>.part" added) stays within a file name's 255
	return known && name.size() > 4 && name.size() < 240 && name.find('/') == std::string::npos &&
		   name.find('\\') == std::string::npos && name != ".png" && name[0] != '.' &&
		   name.compare(name.size() - 4, 4, ".png") == 0;
}

std::vector<WantedCover> ParseWantedList(const std::string& text)
{
	std::vector<WantedCover> wanted;
	size_t start = 0;
	while (start < text.size())
	{
		const size_t end = text.find('\n', start);
		if (end == std::string::npos)
			break; // a last line without its end could be cut: skip it
		const std::string line = text.substr(start, end - start);
		start = end + 1;
		const size_t tab = line.find('\t');
		if (tab == std::string::npos)
			continue;
		WantedCover w{line.substr(0, tab), line.substr(tab + 1)};
		// the addresses (one or more, tab-separated): each one http(s)
		bool urls_ok = !w.url.empty();
		for (size_t s = 0; urls_ok && s <= w.url.size();)
		{
			size_t e = w.url.find('\t', s);
			if (e == std::string::npos)
				e = w.url.size();
			const std::string u = w.url.substr(s, e - s);
			urls_ok = u.compare(0, 8, "https://") == 0 || u.compare(0, 7, "http://") == 0;
			s = e + 1;
		}
		if (SafeCoverFile(w.file) && urls_ok)
			wanted.push_back(w);
	}
	return wanted;
}

int SaveCoverResult(const std::string& covers_dir, const WantedCover& w, int status, const std::vector<uint8_t>& data)
{
	const std::string path = covers_dir + "/" + w.file;
	const std::string base = path.substr(0, path.size() - 4);
	OrbisMkdirs(path.substr(0, path.find_last_of('/')));
	if (status == 200 && !data.empty())
	{
		if (WriteFileAtomicTo(path, data))
		{
			unlink((base + ".refetch").c_str()); // Square's request is done
			return 1;
		}
		OrbisLog("[covers] can't write %s", path.c_str());
		return -1;
	}
	if (status == 404)
	{
		// no new try for 30 days (Square on the shelf asks again); a cover already there stays
		unlink((base + ".refetch").c_str());
		if (FILE* f = fopen((base + ".missing").c_str(), "w"))
		{
			fprintf(f, "%s\n", w.url.c_str());
			fclose(f);
		}
		return 0;
	}
	return -1;
}
} // namespace fe
